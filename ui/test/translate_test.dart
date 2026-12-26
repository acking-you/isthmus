import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/translate/popup_app.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/translate/translator_runner.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_isthmus_api.dart';
import 'fake_translator.dart';
import 'support.dart';

/// A controller over fakes, as the popup's own app wires it.
({
  PopupController popup,
  FakeIsthmusApi api,
  FakeTranslateClient client,
  FakePopupHost host,
})
_popup({Map<String, Object?>? translate}) {
  final api = FakeIsthmusApi(translate: translate);
  final client = FakeTranslateClient();
  final host = FakePopupHost();
  final popup = PopupController(api: api, client: client, host: host);
  addTearDown(popup.dispose);
  return (popup: popup, api: api, client: client, host: host);
}

Future<void> _pumpPopup(
  WidgetTester tester,
  FakeIsthmusApi api,
  FakeTranslateClient client,
  FakePopupHost host,
) async {
  tester.view.physicalSize = const Size(460, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    TranslatorPopupApp(api: api, client: client, host: host),
  );
}

void main() {
  /// The clipboard is private until the user takes it: with nothing
  /// selected it is offered, and nothing is sent.
  test('the clipboard is offered and never sent on its own', () async {
    final (:popup, :api, :client, :host) = _popup();
    api.clipboard = const TakenText(
      text: 'secret plan',
      access: ClipboardAccess.allowed,
    );
    await popup.open(const PopupRequest());
    await pumpEventQueue();
    expect(popup.phase, PopupPhase.input);
    expect(popup.clipboard, 'secret plan');
    expect(client.sent, isEmpty);

    client.always = '秘密计划';
    await popup.useClipboard();
    await pumpEventQueue();
    expect(client.sent, ['secret plan']);
    expect(popup.output, '秘密计划');
    // The clipboard is not a selection: there is nothing to replace.
    expect(popup.canReplace, isFalse);

    // Nor is it one when it is translated at once, and once the popup is
    // closed the next copy is the user's, not the app's late answer.
    api.translate = translateJson(settings: {'withoutSelection': 'clipboard'});
    await popup.open(const PopupRequest(editable: true));
    await pumpEventQueue();
    expect(popup.output, '秘密计划');
    expect(popup.canReplace, isFalse);
    api.calls.clear();
    popup.closed();
    expect(api.calls, ['translate_own_copy']);

    // Beside a password nothing is read, whatever the user's choice for an
    // empty selection.
    api.calls.clear();
    await popup.open(const PopupRequest(secure: true));
    await pumpEventQueue();
    expect(api.calls, ['translate_status']);
    expect(popup.phase, PopupPhase.input);
  });

  /// The shortcut pressed again, or the popup closed, drops the text before
  /// it: a late answer never shows under another original.
  test('a newer text drops the one before it', () async {
    final (:popup, :api, :client, :host) = _popup();
    await popup.open(const PopupRequest(text: 'first'));
    await pumpEventQueue();
    final first = client.last..add('第一');
    await pumpEventQueue();
    expect(popup.output, '第一');

    await popup.open(const PopupRequest(text: 'second'));
    await pumpEventQueue();
    expect(first.hasListener, isFalse);
    client.last
      ..add('第二')
      ..close().ignore();
    await pumpEventQueue();
    expect((popup.source, popup.output), ('second', '第二'));
    expect(popup.phase, PopupPhase.done);

    popup.closed();
    expect((popup.source, popup.output), ('', ''));
    expect(popup.phase, PopupPhase.closed);
  });

  /// A pinned popup is pressed over another selection. Until that is read
  /// the old translation must not be left there to paste, because a paste
  /// already goes to the new place.
  test('a pinned popup never pastes the text before', () async {
    final (:popup, :api, :client, :host) = _popup();
    client.always = '第一';
    await popup.open(const PopupRequest(text: 'first', editable: true));
    await pumpEventQueue();
    popup.togglePin();
    expect((popup.output, popup.canReplace), ('第一', true));

    api.selection = const TakenText(
      text: 'second',
      access: ClipboardAccess.allowed,
    );
    client.always = '第二';
    final opening = popup.open(const PopupRequest(editable: true));
    expect((popup.phase, popup.output), (PopupPhase.waiting, ''));
    expect(popup.canReplace, isFalse);
    // A language picked meanwhile waits for the text.
    popup.choose(Language.ja);
    await popup.replace();
    await opening;
    await pumpEventQueue();
    expect(client.sent, ['first', 'second']);
    expect(host.calls, isNot(contains('giveBack')));

    // Pressed again while the window is giving the keyboard back.
    host.onGiveBack = () => popup.open(const PopupRequest(text: 'third'));
    await popup.replace();
    await pumpEventQueue();
    expect(api.calls.where((call) => call.contains('paste')), isEmpty);
    expect((popup.source, popup.pinned), ('third', false));
  });

  /// Replacing overwrites the user's own text, so only a translation of all
  /// of it that came to its end may, and a paste that did not arrive leaves
  /// it on the clipboard.
  testWidgets('only a whole translation replaces the original', (tester) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final (:popup, :api, :client, :host) = _popup();
    Future<void> open(String text, {bool editable = true}) async {
      await popup.open(PopupRequest(text: text, editable: editable));
      await tester.pump();
    }

    client.failing.add(TranslateFailureKind.truncated);
    await open('cut short');
    expect(popup.canReplace, isFalse);

    client.always = '好';
    await open('a' * (PopupController.confirmAbove + 1));
    expect(popup.phase, PopupPhase.confirm);
    popup.translateBeginning();
    await tester.pump();
    expect(popup.phase, PopupPhase.done);
    expect(popup.canReplace, isFalse);
    popup.retry();
    await tester.pump();
    expect(popup.canReplace, isFalse);

    await open('read only', editable: false);
    expect(popup.canReplace, isFalse);

    await open('all of it');
    expect(popup.canReplace, isTrue);
    api.pastes = false;
    await popup.replace();
    expect(copied, ['好']);
    expect(popup.replaceFailed, isTrue);
    expect(host.calls.last, 'show selection');

    api.pastes = true;
    await popup.replace();
    expect(api.calls.last, 'translate_paste 好');
    expect(popup.phase, PopupPhase.closed);
  });

  /// A stopped gateway is started once, on the user's standing choice, and
  /// never when they turned that off.
  test('a stopped Liftgate is started once, if the user lets it', () async {
    final (:popup, :api, :client, :host) = _popup();
    int starts() =>
        api.calls.where((op) => op == 'translate_liftgate_start').length;
    client
      ..failing.add(TranslateFailureKind.network)
      ..always = '好';
    await popup.open(const PopupRequest(text: 'hello'));
    await pumpEventQueue();
    expect((popup.output, starts()), ('好', 1));

    client.failing.addAll(List.filled(2, TranslateFailureKind.network));
    await popup.open(const PopupRequest(text: 'hello'));
    await pumpEventQueue();
    expect((popup.phase, starts()), (PopupPhase.failed, 2));

    api.translate = translateJson(
      settings: {
        'liftgate': {'autoStart': false},
      },
    );
    client.failing.add(TranslateFailureKind.network);
    await popup.open(const PopupRequest(text: 'hello'));
    await pumpEventQueue();
    expect((popup.phase, starts()), (PopupPhase.failed, 2));
  });

  /// A picked language is for one text unless the user keeps it, and a
  /// choice made in the popup leaves every other choice as it was.
  test('a picked language is kept only when asked', () async {
    final (:popup, :api, :client, :host) = _popup(
      translate: translateJson(settings: {'later': 1}),
    );
    client.always = 'x';
    await popup.open(const PopupRequest(text: 'hello'));
    await pumpEventQueue();
    popup.choose(Language.ja);
    await pumpEventQueue();
    expect(api.calls.last, 'translate_prepare hello ja');
    expect((popup.chosen, popup.kept), (Language.ja, false));

    await popup.open(const PopupRequest(text: 'again'));
    await pumpEventQueue();
    expect(popup.chosen, isNull);

    popup.choose(Language.ja);
    await pumpEventQueue();
    popup.toggleKept();
    await pumpEventQueue();
    expect(popup.kept, isTrue);
    expect(api.translate['settings'], {'later': 1, 'target': 'ja'});

    popup.choose(null);
    await pumpEventQueue();
    expect(popup.chosen, isNull);
    expect(api.translate['settings'], {'later': 1, 'target': null});
  });

  /// Enter sends what is typed, but the Enter that ends a word in an input
  /// method belongs to the input method; Esc closes.
  testWidgets('Enter sends the box, and not a word being composed', (
    tester,
  ) async {
    final api = FakeIsthmusApi();
    final client = FakeTranslateClient()..always = 'Hello';
    final host = FakePopupHost();
    await _pumpPopup(tester, api, client, host);
    host.open(const PopupRequest(knownEmpty: true, locale: Locale('en')));
    await tester.pumpAndSettle();
    expect(host.height, greaterThan(100));

    // The user types at once: the box has the keyboard without a click.
    final input = find.byKey(const Key('popup-input'));
    final box = find.descendant(of: input, matching: find.byType(EditableText));
    final focus = tester.widget<EditableText>(box).focusNode;
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.tap(find.byKey(const Key('popup-pin')));
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue, reason: 'the pin leaves it there');
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(client.sent, isEmpty);

    await tester.enterText(input, '你好');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(client.sent, ['你好']);
    expect(find.textContaining('Hello'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(host.calls.last, 'close');
    expect(find.textContaining('Hello'), findsNothing);
  });

  /// The copy keys take the whole translation without a selection, and in
  /// the input box what is selected there. Text half as large again, in the
  /// least room a window gets, leaves every button within reach.
  testWidgets('the copy keys copy the translation, or cut from the box', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = FakeIsthmusApi();
    final client = FakeTranslateClient()..always = '好';
    final host = FakePopupHost();
    await _pumpPopup(tester, api, client, host);
    Future<void> chord(LogicalKeyboardKey key) async {
      final modifier =
          debugDefaultTargetPlatformOverride == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }

    host.open(
      const PopupRequest(text: 'fine', editable: true, locale: Locale('en')),
    );
    await tester.pumpAndSettle();
    await chord(LogicalKeyboardKey.keyC);
    expect(copied, ['好']);
    expect(find.byKey(const Key('popup-replace')), findsOneWidget);

    host.room = 260;
    host.open(
      PopupRequest(
        text: 'a' * (PopupController.confirmAbove + 1),
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    expect(host.height, lessThanOrEqualTo(260));
    await tester.ensureVisible(find.byKey(const Key('popup-notice-secondary')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('popup-notice-secondary')));
    await tester.pumpAndSettle();
    expect(client.sent.last, hasLength(PopupController.beginning));

    // The question about VS Code takes no room from the buttons, nor does
    // the window cut the languages off.
    host.open(
      const PopupRequest(
        text: 'fine',
        appId: 'com.microsoft.VSCode',
        locale: Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    final copy = find.byKey(const Key('popup-copy'));
    expect(tester.getRect(copy).bottom, lessThanOrEqualTo(260));
    await tester.tap(find.byKey(const Key('popup-direction')));
    await tester.pumpAndSettle();
    final german = find.byKey(const Key('popup-into-de'));
    await tester.ensureVisible(german);
    await tester.pumpAndSettle();
    await tester.tap(german);
    await tester.pumpAndSettle();
    expect(api.calls.last, 'translate_prepare fine de');

    // What is selected stays so when a notice joins the half translation.
    client.always = null;
    host
      ..room = 600
      ..open(const PopupRequest(text: 'fine', locale: Locale('en')));
    await tester.pumpAndSettle();
    client.last.add('half of it');
    await tester.pumpAndSettle();
    SelectableRegionState area() => tester.state<SelectableRegionState>(
      find.descendant(
        of: find.byType(SelectionArea),
        matching: find.byType(SelectableRegion),
      ),
    );
    final before = area()..selectAll();
    await tester.pumpAndSettle();
    client.last.addError(const TranslateFailure(TranslateFailureKind.network));
    client.last.close().ignore();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('popup-notice-primary')), findsOneWidget);
    expect(area(), same(before));
    host.room = 260;

    // A request under way leaves its button in the window too, with two
    // lines of the original.
    host.open(PopupRequest(text: 'word ' * 40, locale: const Locale('en')));
    await tester.pumpAndSettle();
    final stop = find.byKey(const Key('popup-stop'));
    expect(tester.getRect(stop).bottom, lessThanOrEqualTo(260));

    // The same with an empty box, however much is typed into it.
    host.open(
      const PopupRequest(
        knownEmpty: true,
        trusted: false,
        appId: 'com.microsoft.VSCode',
        locale: Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('popup-input')), 'a\n' * 12);
    await tester.pumpAndSettle();
    final translate = find.byKey(const Key('popup-translate'));
    expect(tester.getRect(translate).bottom, lessThanOrEqualTo(260));
    host.room = 600;

    host.open(const PopupRequest(knownEmpty: true, locale: Locale('en')));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('popup-input'));
    await tester.enterText(input, 'draft');
    await chord(LogicalKeyboardKey.keyA);
    await chord(LogicalKeyboardKey.keyX);
    expect(copied, ['好', 'draft']);
    expect(find.text('draft'), findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  /// The app whose shortcut the popup takes is asked about once, and gets
  /// it back when the user says so.
  testWidgets('VS Code can have its shortcut back', (tester) async {
    final api = FakeIsthmusApi();
    final client = FakeTranslateClient()..always = '好';
    final host = FakePopupHost();
    await _pumpPopup(tester, api, client, host);
    const request = PopupRequest(
      text: 'hello',
      appId: 'com.microsoft.VSCode',
      appName: 'Code',
    );
    host.open(request);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('popup-leave-it')));
    await tester.pumpAndSettle();
    expect(api.translate['settings'], {
      'exceptions': [
        {'id': 'com.microsoft.VSCode', 'name': 'Code'},
      ],
      'vscodeAsked': true,
    });
    host.open(request);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('popup-leave-it')), findsNothing);
  });

  /// The runner takes exactly the shortcut that was saved, lets go of it
  /// while a new one is recorded, and never gets one that would swallow a
  /// letter.
  testWidgets('a recorded shortcut is taken, a bare letter is not', (
    tester,
  ) async {
    final api = FakeIsthmusApi();
    final runner = FakeTranslatorRunner();
    await pumpApp(
      tester,
      api,
      page: AppPage.translate,
      translatorRunner: runner,
    );
    expect(runner.configured.single, containsPair('control', true));

    await tester.tap(find.byKey(const Key('translate-change-shortcut')));
    await settle(tester);
    expect(runner.pauses, [true]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await settle(tester);
    expect(find.byKey(const Key('translate-shortcut-warning')), findsOneWidget);
    expect(api.translate['settings'], isEmpty);

    runner.answers = ShortcutState.taken;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(runner.pauses, [true, false]);
    expect((api.translate['settings'] as Map)['shortcut'], {
      'key': 'KeyT',
      'control': true,
      'option': false,
      'shift': false,
      'command': false,
    });
    // Taken by another program: the page says so rather than nothing.
    expect(find.byKey(const Key('translate-shortcut-warning')), findsOneWidget);

    await tester.tap(find.byKey(const Key('translate-enabled')));
    await settle(tester);
    expect(runner.configured.last, containsPair('code', null));
    await finish(tester);
  });

  /// The key goes to the vault and is never on screen again; the address
  /// and the model are saved when their field is left.
  testWidgets('a service of the user\'s own is saved and tested', (
    tester,
  ) async {
    final api = FakeIsthmusApi(translate: translateJson(liftgate: null));
    final client = FakeTranslateClient()..always = '你好';
    await pumpApp(
      tester,
      api,
      page: AppPage.translate,
      size: const Size(980, 1400),
      translateClient: client,
    );
    await tester.tap(find.byKey(const Key('translate-go-custom')));
    await settle(tester);

    Future<void> enter(String key, String text) async {
      await tester.enterText(find.byKey(Key(key)), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
    }

    await enter('translate-url', 'api.example.com');
    expect(find.textContaining('starts with http'), findsOneWidget);
    await enter('translate-url', 'https://api.example.com/v1');
    await enter('translate-key', 'sk-secret');
    await enter('translate-model', 'small');
    expect(api.translate['settings'], {
      'provider': 'custom',
      'custom': {'url': 'https://api.example.com/v1', 'model': 'small'},
    });
    expect(api.calls, contains('translate_key_set saved'));
    expect(find.text('sk-secret'), findsNothing);

    await tester.tap(find.byKey(const Key('translate-test')));
    await settle(tester);
    expect(find.text('Working'), findsOneWidget);
    client.failing.add(TranslateFailureKind.badKey);
    await tester.tap(find.byKey(const Key('translate-test')));
    await settle(tester);
    expect(find.textContaining('refused the key'), findsOneWidget);
    await finish(tester);
  }, variant: TargetPlatformVariant.desktop());
}
