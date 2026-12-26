import 'dart:async';

import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/translate/translator_runner.dart';
import 'package:isthmus_ui/src/common/update_proxy.dart';

/// A translation service in memory. Each request's answer is written by the
/// test, so it can stop anywhere.
class FakeTranslateClient implements TranslateClient {
  final List<StreamController<String>> answers = [];

  /// The bodies sent, in order.
  final List<Object?> sent = [];

  /// Failures the next requests end in, at once.
  final List<TranslateFailureKind> failing = [];

  /// When set, every request is answered with it.
  String? always;
  bool up = true;
  List<String> listed = const ['quick-model', 'large-model'];

  StreamController<String> get last => answers.last;

  @override
  Stream<String> translate(
    TranslateRequest request, {
    UpdateProxy proxy = const UpdateProxy.environment(),
  }) {
    sent.add((request.body as Map?)?['text']);
    final answer = StreamController<String>();
    answers.add(answer);
    if (failing.isNotEmpty) {
      answer
        ..addError(TranslateFailure(failing.removeAt(0), host: 'example.com'))
        ..close();
    } else if (always case final text?) {
      answer
        ..add(text)
        ..close();
    }
    return answer.stream;
  }

  @override
  Future<List<String>> models(
    Translation service, {
    UpdateProxy proxy = const UpdateProxy.environment(),
  }) async => listed;

  @override
  Future<bool> healthy(Uri health) async => up;
}

/// The popup's window, remembered rather than shown.
class FakePopupHost implements PopupHost {
  final List<String> calls = [];
  double height = 0;

  /// How tall the window may grow.
  double room = 600;

  /// Whether the app in front takes the keyboard back.
  bool givesBack = true;

  /// Runs while the window gives the keyboard back.
  void Function()? onGiveBack;
  late void Function(PopupRequest request) open;
  late void Function() closed;

  @override
  void listen({
    required void Function(PopupRequest request) onOpen,
    required void Function() onClosed,
  }) {
    open = onOpen;
    closed = onClosed;
  }

  @override
  Future<double> show(PopupAnchor anchor) async {
    calls.add('show ${anchor.name}');
    return room;
  }

  @override
  Future<void> resize(double next) async => height = next;

  @override
  Future<void> close() async => calls.add('close');

  @override
  Future<void> pin(bool pinned) async => calls.add('pin $pinned');

  @override
  Future<void> drag() async => calls.add('drag');

  @override
  Future<bool> giveBack() async {
    calls.add('giveBack');
    onGiveBack?.call();
    return givesBack;
  }

  @override
  Future<void> openSettings() async => calls.add('openSettings');
}

/// The runner's side of the shortcut, which takes nothing from the system.
class FakeTranslatorRunner implements TranslatorRunner {
  final List<Map<String, Object?>?> configured = [];
  final List<bool> pauses = [];
  ShortcutState answers = ShortcutState.on;
  late void Function() openSettings;

  @override
  void listen({required void Function() onOpenSettings}) =>
      openSettings = onOpenSettings;

  @override
  Future<ShortcutState> configure(Map<String, Object?>? choices) async {
    configured.add(choices);
    return answers;
  }

  @override
  Future<ShortcutState> pause(bool paused) async {
    pauses.add(paused);
    return answers;
  }

  @override
  Future<void> open() async {}
}
