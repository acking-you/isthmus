import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/state/app_store.dart' show StoreAction;
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/translate/translator_runner.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';

/// Whether the gateway answers.
enum GatewayState { unknown, running, stopped, starting }

/// How the last test of the service went.
enum ServiceTest { none, testing, ok, failed }

/// The translator as the Translate page and the app see it: Rust's
/// snapshot, the edits on their way, the service's health, and the shortcut
/// the runner holds.
///
/// An edit shows at once and is sent once the ones before it have landed,
/// built on the choices as they left them. A refused one drops only itself.
class TranslateStore extends ChangeNotifier {
  TranslateStore({
    required this.api,
    required this.client,
    this.runner,
    this.onFailure,
  }) {
    runner?.listen(onOpenSettings: () => onOpenSettings?.call());
  }

  final IsthmusApiClient api;
  final TranslateClient client;

  /// Null where there is no desktop runner, as in a test.
  final TranslatorRunner? runner;

  /// Told about every failed call; the app turns it into a toast.
  void Function(StoreAction action, IsthmusCallException error)? onFailure;

  /// The popup asks for the settings.
  void Function()? onOpenSettings;

  /// Why the translator cannot be read, or null.
  IsthmusCallException? error;
  GatewayState gateway = GatewayState.unknown;
  ShortcutState shortcut = ShortcutState.off;
  ServiceTest test = ServiceTest.none;

  /// Why the last test failed.
  TranslateFailure? testFailure;

  TranslateStatus? _saved;
  final List<TranslateSettings Function(TranslateSettings)> _pending = [];
  Future<void> _writes = Future.value();
  int _writing = 0;
  UpdateProxy _proxy = const UpdateProxy.environment();
  Map<String, Object?> _popupContext = const {};
  Map<String, Object?>? _configured;
  Future<void> _configures = Future.value();
  int _tests = 0;
  bool _disposed = false;

  /// The snapshot with the edits on their way laid over it, or null before
  /// the first read lands.
  TranslateStatus? get status {
    final saved = _saved;
    if (saved == null || _pending.isEmpty) return saved;
    return saved.withSettings(
      _pending.fold(saved.settings, (settings, edit) => edit(settings)),
    );
  }

  /// The main app's own choices that the translator follows.
  void setPrefs({
    required UpdateProxy proxy,
    required Map<String, Object?> popupContext,
  }) {
    _proxy = proxy;
    _popupContext = popupContext;
    _configure();
  }

  // --- Reads.

  /// Reads the snapshot, after the writes in flight, so a hint one of them
  /// caused never brings an older copy back.
  Future<void> refresh() =>
      _writes = _writing == 0 ? _read() : _writes.then((_) => _read());

  Future<void> _read() async {
    try {
      _take(await api.translateStatus());
    } catch (failure) {
      error = _asCallException(failure);
      _notify();
    }
  }

  void _take(TranslateStatus next) {
    if (_disposed) return;
    final before = _saved;
    _saved = next;
    error = null;
    // A test vouches only for the service it was made with.
    if (before != null &&
        (before.settings.provider != next.settings.provider ||
            before.settings.customUrl != next.settings.customUrl ||
            before.settings.customModel != next.settings.customModel ||
            before.settings.liftgateModel != next.settings.liftgateModel ||
            before.keySaved != next.keySaved ||
            before.liftgate != next.liftgate)) {
      _forgetTest();
    }
    if (before?.liftgate != next.liftgate && gateway != GatewayState.starting) {
      gateway = GatewayState.unknown;
    }
    _notify();
    _configure();
  }

  void _forgetTest() {
    _tests++;
    test = ServiceTest.none;
    testFailure = null;
  }

  /// Asks the gateway whether it is there; the page does while it shows.
  Future<void> checkGateway() async {
    final url = _saved?.liftgate?.url;
    if (url == null || gateway == GatewayState.starting) return;
    final up = await client.healthy(Uri.parse('$url/healthz'));
    if (gateway == GatewayState.starting || _saved?.liftgate?.url != url) {
      return;
    }
    gateway = up ? GatewayState.running : GatewayState.stopped;
    _notify();
  }

  /// The models the chosen service lists.
  Future<List<String>> models() async {
    try {
      return await client.models(await api.translatePrepare(), proxy: _proxy);
    } catch (_) {
      return const [];
    }
  }

  /// The apps that could keep the shortcut.
  Future<List<TranslateApp>> apps() async {
    try {
      return await api.translateApps();
    } catch (error) {
      onFailure?.call(StoreAction.translateApps, _asCallException(error));
      return const [];
    }
  }

  // --- Writes.

  /// Changes the choices with [edit]; answers whether Rust saved them.
  Future<bool> update(TranslateSettings Function(TranslateSettings) edit) {
    _pending.add(edit);
    _notify();
    return _write(StoreAction.translateSave, () async {
      final settings = (_saved ?? await api.translateStatus()).settings;
      return api.translateSave(edit(settings));
    }, () => _pending.remove(edit));
  }

  /// Saves the key of the user's own service, or with null forgets it.
  Future<bool> setKey(String? key) => _write(
    StoreAction.translateKey,
    () => api.translateSetKey(key),
    // One key in the place of another changes nothing in the snapshot.
    _forgetTest,
  );

  Future<bool> _write(
    StoreAction action,
    Future<TranslateStatus> Function() send,
    void Function() landed,
  ) {
    final done = Completer<bool>();
    _writing++;
    _writes = _writes.then((_) async {
      TranslateStatus? next;
      try {
        next = await send();
      } catch (error) {
        if (!_disposed) onFailure?.call(action, _asCallException(error));
      }
      landed();
      _writing--;
      if (next != null) {
        _take(next);
      } else {
        _notify();
      }
      done.complete(next != null);
    });
    return done.future;
  }

  /// Runs `lg up`.
  Future<void> startLiftgate() async {
    gateway = GatewayState.starting;
    _notify();
    try {
      await api.translateStartLiftgate();
    } catch (error) {
      onFailure?.call(StoreAction.translateStart, _asCallException(error));
    }
    gateway = GatewayState.unknown;
    await refresh();
    await checkGateway();
  }

  /// Sends one small request to the chosen service.
  Future<void> runTest() async {
    if (test == ServiceTest.testing) return;
    test = ServiceTest.testing;
    testFailure = null;
    _notify();
    // Edits first: the button may be what took the focus from a field. One
    // that lands clears the last test.
    await _writes;
    final number = ++_tests;
    test = ServiceTest.testing;
    _notify();
    TranslateFailure? failure;
    try {
      final probe = await api.translatePrepare();
      await client.translate(probe.request, proxy: _proxy).drain<void>();
    } on TranslateFailure catch (error) {
      // An answer that stops early is still one.
      if (error.kind != TranslateFailureKind.truncated) failure = error;
    } on IsthmusCallException catch (error) {
      failure = TranslateFailure(
        error.code == ErrorCode.notConfigured
            ? TranslateFailureKind.notConfigured
            : TranslateFailureKind.internal,
        detail: error.message,
      );
    } catch (error) {
      failure = TranslateFailure(
        TranslateFailureKind.internal,
        detail: '$error',
      );
    }
    if (number != _tests) return;
    test = failure == null ? ServiceTest.ok : ServiceTest.failed;
    testFailure = failure;
    _notify();
    unawaited(checkGateway());
  }

  // --- The shortcut.

  /// Hands the runner the shortcut when anything about it has changed.
  void _configure() {
    final runner = this.runner;
    final status = _saved;
    if (runner == null || status == null || _disposed) return;
    final settings = status.settings;
    final keys = settings.shortcut;
    final next = <String, Object?>{
      // Without a code the runner holds no shortcut, but still knows the
      // rest for a popup opened from the page.
      'code': settings.enabled ? status.shortcutCode : null,
      'control': keys.control,
      'option': keys.option,
      'shift': keys.shift,
      'command': keys.command,
      'keptBy': status.keptBy,
      'context': _popupContext,
    };
    if (jsonEquals(next, _configured)) return;
    _configured = next;
    _hold(() => runner.configure(next));
  }

  /// Lets go of the shortcut while a new one is recorded.
  void pause(bool paused) {
    final runner = this.runner;
    if (runner != null) _hold(() => runner.pause(paused));
  }

  Future<void> openPopup() async {
    try {
      await runner?.open();
    } catch (error) {
      debugPrint('The popup did not open: $error');
    }
  }

  void _hold(Future<ShortcutState> Function() ask) {
    _configures = _configures.then((_) async {
      try {
        shortcut = await ask();
      } catch (error) {
        debugPrint('The shortcut was not taken: $error');
        shortcut = ShortcutState.off;
      }
      _notify();
    });
  }

  static IsthmusCallException _asCallException(Object error) =>
      error is IsthmusCallException
      ? error
      : IsthmusCallException('$error', code: ErrorCode.internal);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
