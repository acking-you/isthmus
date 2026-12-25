/// What the popup is doing, from the press of the shortcut to the paste.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';

enum PopupPhase {
  /// Out of sight, holding no text.
  closed,

  /// Nothing was selected: the user types, pastes or takes the clipboard.
  input,

  /// A very long text waits for the user's word.
  confirm,

  /// Liftgate is being started.
  starting,

  /// Sent, with nothing back yet.
  waiting,
  streaming,
  done,
  failed,
}

/// The popup's one state. Every press of the shortcut starts over, and
/// anything still under way for the press before it is dropped: each step
/// checks that its [_run] is still the newest one.
class PopupController extends ChangeNotifier {
  PopupController({
    required this.api,
    required this.client,
    required this.host,
    this.patience = const Duration(seconds: 12),
  });

  final IsthmusApiClient api;
  final TranslateClient client;
  final PopupHost host;

  /// How long the first word may take before the popup says so.
  final Duration patience;

  /// A text longer than this is not sent before the user agrees to it.
  static const confirmAbove = 8000;

  /// What is sent of it when the user wants only the start.
  static const beginning = 2000;

  PopupPhase phase = PopupPhase.closed;

  /// Incremented with every press of the shortcut, so the view starts afresh.
  int session = 0;

  /// The text being translated.
  String source = '';

  /// The translation, as far as it has come.
  String get output => '$_output';
  final StringBuffer _output = StringBuffer();

  /// Why it stopped, in [PopupPhase.failed], or with an incomplete one,
  /// in [PopupPhase.done].
  TranslateFailure? failure;

  /// The way and the service of the last request.
  Translation? translation;

  /// The model is taking its time.
  bool slow = false;
  bool pinned = false;

  /// The whole selection is translated and can be replaced. Part of a
  /// translation never overwrites the original.
  bool get canReplace => _complete && !_cut && !_typed && _request.editable;

  /// The system does not let Isthmus read selections yet.
  bool get needsPermission => !_request.trusted;

  /// The app whose own shortcut the popup just took, asked about once.
  String? takenFrom;

  /// The clipboard's text, offered under the empty input box.
  String? clipboard;

  /// The clipboard may hold text, but macOS will ask before Isthmus reads
  /// it, so it is not read until the user takes it.
  bool clipboardAsks = false;

  /// The paste did not reach the app: the translation is on the clipboard.
  bool replaceFailed = false;

  /// How tall the window may grow where it is, or zero out of sight.
  double room = 0;

  /// Incremented when the window is put up, which it is at the size it had
  /// before: the view then says how tall it is again.
  int shows = 0;

  TranslateStatus? _status;
  PopupRequest _request = const PopupRequest();
  Language? _once;

  /// The user typed the text, or took it off the clipboard.
  bool _typed = false;

  /// The app copied nothing in time, and may still.
  bool _copyMayCome = false;

  /// The user agreed to send a very long text.
  bool _agreed = false;

  /// Only the start of the text is left.
  bool _cut = false;

  /// The translation came to its end.
  bool _complete = false;
  int _run = 0;
  StreamSubscription<String>? _stream;
  Completer<void>? _streaming;
  Timer? _slowTimer;
  Future<void> _saves = Future.value();
  bool _disposed = false;

  TranslateSettings? get _settings => _status?.settings;

  /// The language the user picked, for this text or for good, or null while
  /// the automatic rule decides.
  Language? get chosen {
    final direction = translation?.direction;
    if (direction != null && phase != PopupPhase.input) {
      return direction.automatic ? null : direction.target;
    }
    return _once ?? _settings?.target;
  }

  /// [chosen] is kept for the texts to come.
  bool get kept => _once == null || _once == _settings?.target;

  bool get busy =>
      phase == PopupPhase.starting ||
      phase == PopupPhase.waiting ||
      phase == PopupPhase.streaming;

  UpdateProxy get _proxy => _request.proxy;

  /// The service and its model, as far as they are known.
  (String server, String model) get service {
    final last = translation;
    if (last != null) return (serverName(last), last.model);
    final settings = _settings;
    final found = _status?.liftgate;
    return switch (settings?.provider) {
      TranslateProvider.custom => (
        Uri.tryParse(settings!.customUrl)?.host ?? '',
        settings.customModel,
      ),
      TranslateProvider.liftgate when found != null => (
        'Liftgate',
        settings!.liftgateModel.isEmpty ? found.model : settings.liftgateModel,
      ),
      _ => ('', ''),
    };
  }

  /// The gateway of this computer can be started from here.
  bool get canStartLiftgate =>
      translation?.provider == TranslateProvider.liftgate &&
      (_status?.liftgate?.canStart ?? false);

  // --- Opening and closing.

  /// The shortcut was pressed. The keyboard is still in the app in front,
  /// so its selection can be copied before the popup shows.
  Future<void> open(PopupRequest request) async {
    final run = _restart();
    _request = request;
    _once = null;
    _typed = _agreed = _cut = false;
    clipboard = null;
    clipboardAsks = false;
    replaceFailed = false;
    takenFrom = null;
    session++;
    final reading = _readStatus();
    var text = request.text;
    if (_blank(text) &&
        !request.knownEmpty &&
        !request.secure &&
        request.trusted) {
      text = (await _take(api.translateCopy))?.text;
      _copyMayCome = _blank(text);
    }
    await reading;
    if (run != _run) return;
    _noticeTakeover();

    var anchor = PopupAnchor.selection;
    if (_blank(text)) {
      anchor = PopupAnchor.screen;
      if (!request.secure && (_settings?.useClipboard ?? false)) {
        // The user chose this, so macOS may ask about it.
        text = (await _take(() => api.translateClipboard(ask: true)))?.text;
        if (run != _run) return;
        // It is not a selection, so it replaces none.
        _typed = !_blank(text);
      }
    }
    translation = null;
    if (_blank(text)) {
      source = '';
      // Beside a password the clipboard may hold one: it is read only when
      // the user takes it.
      clipboardAsks = request.secure;
      _enter(PopupPhase.input);
      if (!request.secure) unawaited(_offerClipboard(run));
    } else {
      source = text!;
      unawaited(_translate(run));
    }
    await _show(anchor);
  }

  Future<void> _show(PopupAnchor anchor) async {
    final tall = await host.show(anchor);
    if (phase == PopupPhase.closed) return;
    room = tall;
    shows++;
    _notify();
  }

  /// The window is gone. Nothing of the text is kept.
  void closed() {
    _restart();
    // Back in another app, the next copy is the user's own.
    if (_copyMayCome) unawaited(_ownCopy());
    pinned = false;
    room = 0;
    source = '';
    _output.clear();
    translation = null;
    clipboard = null;
    _enter(PopupPhase.closed);
  }

  Future<void> close() async {
    closed();
    await host.close();
  }

  Future<void> openSettings() async {
    closed();
    await host.openSettings();
  }

  Future<void> grantPermission() async {
    try {
      await api.requestPermission(PermissionKind.accessibility);
    } catch (error) {
      debugPrint('Accessibility could not be asked for: $error');
    }
    await close();
  }

  void togglePin() {
    pinned = !pinned;
    unawaited(host.pin(pinned));
    _notify();
  }

  Future<void> _readStatus() async {
    try {
      _status = await api.translateStatus();
    } catch (error) {
      // The request says what is wrong, if anything is.
      debugPrint('The translator could not be read: $error');
    }
  }

  Future<TakenText?> _take(Future<TakenText> Function() read) async {
    try {
      return await read();
    } catch (error) {
      debugPrint('No text could be taken: $error');
      return null;
    }
  }

  Future<void> _offerClipboard(int run) async {
    final taken = await _take(api.translateClipboard);
    if (run != _run || phase != PopupPhase.input || taken == null) return;
    clipboard = taken.text;
    clipboardAsks = taken.access == ClipboardAccess.ask;
    _notify();
  }

  void _noticeTakeover() {
    final status = _status;
    if (status == null ||
        status.settings.vscodeAsked ||
        status.settings.shortcut != Shortcut.standard ||
        !matchesApp(status.codeEditors, _request.appId)) {
      return;
    }
    takenFrom = _request.appName.isEmpty ? _request.appId : _request.appName;
  }

  /// Answers the question in [takenFrom]: whether the app keeps its own
  /// shortcut from now on.
  void answerTakeover({required bool leaveIt}) {
    takenFrom = null;
    _notify();
    final app = (id: _request.appId, name: _request.appName);
    _save(
      (settings) => leaveIt
          ? settings.withExceptions([app]).withVscodeAsked()
          : settings.withVscodeAsked(),
    );
  }

  // --- What to translate, and into what.

  /// Translates what the user typed.
  void submit(String text) {
    if (_blank(text)) return;
    _typed = true;
    _agreed = _cut = false;
    source = text;
    unawaited(_translate(_restart()));
  }

  /// Translates the clipboard, which the user took by hand.
  Future<void> useClipboard() async {
    final run = _run;
    final text =
        clipboard ??
        (await _take(() => api.translateClipboard(ask: true)))?.text;
    if (run != _run) return;
    if (_blank(text)) {
      clipboardAsks = false;
      _notify();
    } else {
      submit(text!);
    }
  }

  /// Translates into [language] this once, or by the automatic rule again
  /// from now on.
  void choose(Language? language) {
    _once = language;
    if (language == null && _settings?.target != null) {
      _save((settings) => settings.withTarget(null));
    }
    _again();
  }

  /// Keeps the chosen language, or stops keeping it.
  void toggleKept() {
    final language = chosen;
    if (language == null) return;
    final keep = !kept;
    _once = language;
    _save((settings) => settings.withTarget(keep ? language : null));
    _notify();
  }

  void retry() => _again();

  void translateAll() {
    _agreed = true;
    unawaited(_translate(_restart()));
  }

  void translateBeginning() {
    source = '${source.characters.take(beginning)}';
    _cut = true;
    translateAll();
  }

  /// Starts a stopped gateway by hand, and translates.
  void startLiftgate() => unawaited(_translate(_restart(), start: true));

  void _again() {
    if (phase == PopupPhase.input) {
      _notify();
    } else {
      unawaited(_translate(_restart()));
    }
  }

  /// Keeps what has come so far, or goes back to where the text came from.
  void stop() {
    if (!busy) return;
    final streamed = phase == PopupPhase.streaming;
    _restart();
    if (streamed) {
      _enter(PopupPhase.done);
    } else if (_typed) {
      _enter(PopupPhase.input);
    } else {
      unawaited(close());
    }
  }

  // --- The translation.

  Future<void> _translate(int run, {bool start = false}) async {
    _output.clear();
    _complete = false;
    failure = null;
    replaceFailed = false;
    _enter(PopupPhase.waiting);
    var started = false;
    try {
      // The choice of a language is saved before it is used.
      await _saves;
      if (run != _run) return;
      while (true) {
        final next = await api.translatePrepare(text: source, target: _once);
        if (run != _run) return;
        translation = next;
        if (!_agreed && source.length > confirmAbove) {
          return _enter(PopupPhase.confirm);
        }
        try {
          await _receive(run, next);
          if (run != _run) return;
          _complete = true;
          return _enter(PopupPhase.done);
        } on TranslateFailure catch (failure) {
          if (run != _run) return;
          final stopped =
              failure.kind == TranslateFailureKind.network &&
              next.provider == TranslateProvider.liftgate &&
              (next.autoStart || start) &&
              _output.isEmpty;
          if (!stopped || started) rethrow;
        }
        // Nobody listens there. The gateway is started once, and the
        // request prepared again: its port or key may be new.
        started = true;
        _enter(PopupPhase.starting);
        await api.translateStartLiftgate();
        if (run != _run) return;
        _enter(PopupPhase.waiting);
      }
    } on TranslateFailure catch (error) {
      _fail(run, error);
    } on IsthmusCallException catch (error) {
      _fail(
        run,
        TranslateFailure(switch (error.code) {
          ErrorCode.notConfigured => TranslateFailureKind.notConfigured,
          ErrorCode.unavailable => TranslateFailureKind.liftgate,
          _ => TranslateFailureKind.internal,
        }, detail: error.message),
      );
    } catch (error) {
      _fail(
        run,
        TranslateFailure(TranslateFailureKind.internal, detail: '$error'),
      );
    }
  }

  Future<void> _receive(int run, Translation next) async {
    final done = _streaming = Completer<void>();
    _slowTimer = Timer(patience, () {
      slow = true;
      _notify();
    });
    _stream = client
        .translate(next.request, proxy: _proxy)
        .listen(
          (text) {
            _output.write(text);
            _slowTimer?.cancel();
            _enter(PopupPhase.streaming);
          },
          onError: (Object error, StackTrace stack) {
            if (!done.isCompleted) done.completeError(error, stack);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    try {
      await done.future;
    } finally {
      if (run == _run) _hangUp();
    }
  }

  void _fail(int run, TranslateFailure error) {
    if (run != _run) return;
    failure = error;
    _enter(
      error.kind == TranslateFailureKind.truncated && _output.isNotEmpty
          ? PopupPhase.done
          : PopupPhase.failed,
    );
  }

  // --- What to do with it.

  /// Copies the translation, or the part of it that is selected.
  Future<void> copy([String? selected]) async {
    final text = selected ?? output;
    await _ownCopy();
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// Tells Isthmus that a copy from now on is the user's.
  Future<void> _ownCopy() async {
    _copyMayCome = false;
    try {
      await api.translateOwnCopy();
    } catch (error) {
      debugPrint('The copy may be taken for the app\'s: $error');
    }
  }

  /// Pastes the translation over the selection. When it does not get there
  /// the popup comes back and says that it is on the clipboard instead.
  Future<void> replace() async {
    if (phase != PopupPhase.done || !canReplace) return;
    final run = _run;
    final text = output;
    var pasted = false;
    try {
      pasted = await host.giveBack() && await api.translatePaste(text);
    } catch (error) {
      debugPrint('The translation was not pasted: $error');
    }
    // Pressed again meanwhile: the popup belongs to another text.
    if (run != _run) return;
    if (pasted) return closed();
    pinned = false;
    await copy();
    replaceFailed = true;
    await _show(PopupAnchor.selection);
  }

  // --- The parts.

  /// Drops whatever is under way and answers the new run's number.
  int _restart() {
    _hangUp();
    return ++_run;
  }

  void _hangUp() {
    _slowTimer?.cancel();
    slow = false;
    unawaited(_stream?.cancel());
    _stream = null;
    final streaming = _streaming;
    if (streaming != null && !streaming.isCompleted) streaming.complete();
    _streaming = null;
  }

  /// One change after the other, each on the choices as they are then.
  void _save(TranslateSettings Function(TranslateSettings) edit) {
    final now = _status;
    if (now != null) _status = now.withSettings(edit(now.settings));
    _saves = _saves.then((_) async {
      try {
        final latest = await api.translateStatus();
        _status = await api.translateSave(edit(latest.settings));
      } catch (error) {
        debugPrint('The translator\'s choice was not saved: $error');
      }
      _notify();
    });
  }

  void _enter(PopupPhase next) {
    phase = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static bool _blank(String? text) => text == null || text.trim().isEmpty;

  @override
  void dispose() {
    _disposed = true;
    _restart();
    super.dispose();
  }
}

/// The service as a sentence names it: Liftgate, or the server's address.
String serverName(Translation? translation, [TranslateFailure? failure]) {
  if (translation?.provider == TranslateProvider.liftgate) return 'Liftgate';
  final host = failure?.host ?? '';
  return host.isNotEmpty ? host : translation?.base.host ?? '';
}

/// Whether [id] is one of [patterns], where `*` ends a prefix.
bool matchesApp(List<String> patterns, String id) {
  final app = id.toLowerCase();
  return app.isNotEmpty &&
      patterns.any((entry) {
        final pattern = entry.toLowerCase();
        return pattern.endsWith('*')
            ? app.startsWith(pattern.substring(0, pattern.length - 1))
            : app == pattern;
      });
}
