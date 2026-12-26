import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/src/common/format_bytes.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/devices_page.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_isthmus_api.dart';
import 'support.dart';

const _pc = '0123456789abcdef';
const _laptop = '1111222233334444';

LinkStore _link(WidgetTester tester) =>
    AppScope.of(tester.element(find.byType(DevicesPage))).store.link;

/// Tells the app file sharing changed, as Rust's hint would.
Future<void> _hint(WidgetTester tester) async {
  changes.add(const Change(ChangeKind.link));
  await settle(tester);
}

void main() {
  /// A drop stages ordered, unique paths and waits for confirmation.
  testWidgets('dropped files wait, and Send hands them to that device', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(peers: [peerJson(_pc, 'Desk PC')]),
    );
    await pumpApp(
      tester,
      api,
      page: AppPage.devices,
      size: const Size(760, 560),
    );
    final send = find.byKey(const Key('peer-send-$_pc'));
    expect(tester.widget<ButtonStyleButton>(send).onPressed, isNull);

    _link(tester)
        .stage(['/Users/me/Trip', '/Users/me/notes.txt', '/Users/me/Trip']);
    await settle(tester);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('Send 2 items'), findsOneWidget);

    // Collecting a large folder can outlast a second click or drop.
    final gate = api.writeGate = Completer<void>();
    await tester.tap(send);
    final duplicate = _link(tester).sendStaged(_pc);
    _link(tester).stage(['/Users/me/later.txt']);
    await tester.pump();
    final blocked = tester.widget<ButtonStyleButton>(send).onPressed == null;
    gate.complete();
    await settle(tester);
    expect(api.calls.where((op) => op.startsWith('link_send')), [
      'link_send $_pc /Users/me/Trip|/Users/me/notes.txt',
    ]);
    expect(await duplicate, isFalse);
    expect(blocked, isTrue);
    expect(_link(tester).staged, ['/Users/me/later.txt']);
    expect(tester.widget<ButtonStyleButton>(send).onPressed, isNotNull);
    api.link = linkJson(
      peers: [peerJson(_pc, 'Desk PC')],
      transfers: [
        transferJson('unrelated'),
        transferJson('sent-1', name: 'later.txt'),
      ],
    );
    await tester.tap(send);
    await settle(tester);
    expect(api.calls, contains('link_send $_pc /Users/me/later.txt'));
    expect(
      find.byKey(const Key('transfer-cancel-sent-1')).hitTestable(),
      findsOneWidget,
    );
    expect(_link(tester).staged, isEmpty);
    final batch = [for (var i = 0; i < 1000; i++) '/photos/相片 $i.jpg'];
    api.calls.clear();
    const channel = MethodChannel('isthmus/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      reads++;
      return {'bytes': 55091};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    _link(tester).stage([...batch, ...batch]);
    await settle(tester);
    expect(_link(tester).staged, batch);
    expect(api.calls.where((op) => op.startsWith('link_send')), isEmpty);
    expect(send.hitTestable(), findsOneWidget);
    // A tall screen can show more than 32 tiles at once. A peer status
    // change should neither evict visible metadata nor regenerate previews.
    tester.view.physicalSize = const Size(2100, 1820);
    await settle(tester);
    final visible = find.textContaining('相片').evaluate().length;
    expect(visible, greaterThan(32));
    expect(find.textContaining('55.1 KB'), findsNWidgets(visible));
    final before = reads;
    expect(before, lessThan(batch.length));
    api.link = linkJson(peers: [peerJson(_pc, 'Desk PC', online: false)]);
    await _hint(tester);
    expect(reads, before);
    await tester.tap(find.byKey(const Key('devices-staged-clear')));
    await settle(tester);
    expect(_link(tester).staged, isEmpty);
    expect(api.calls.where((op) => op.startsWith('link_send')), isEmpty);
    await finish(tester);
  });

  testWidgets(
    'a draft survives pairing, duplicate drops and changing layouts',
    (tester) async {
      const channel = MethodChannel('isthmus/files');
      final messenger = tester.binding.defaultBinaryMessenger;
      const folder = '/Users/me/Trip.2026';
      const file = '/Users/me/photo.jpg';
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'pick') {
          return call.arguments == true ? [folder] : [file];
        }
        expect(call.method, 'preview');
        return call.arguments == folder ? {'folder': true} : {'bytes': 2345678};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = FakeIsthmusApi();
      await pumpApp(
        tester,
        api,
        page: AppPage.devices,
        size: const Size(760, 560),
      );
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(Key(key)));
        await settle(tester);
      }

      await tap('files-add');
      await tap('pick-files');
      expect(find.textContaining('2.3 MB'), findsOneWidget);
      await tap('inspect-$file');
      expect(find.text(file), findsOneWidget);
      expect(
        tester.getSemantics(find.text(file)).flagsCollection.isTextField,
        isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const Key('file-details')), findsNothing);
      await tap('files-add');
      await tap('pick-folders');
      expect(find.text('Folder'), findsOneWidget);
      await tap('files-list');
      expect(find.textContaining(folder), findsOneWidget);
      await tap('remove-$folder');
      await tap('files-pair');
      final link = _link(tester);
      expect(link.reviewing, isFalse);
      expect(link.staged, [file]);
      api.link = linkJson(peers: [peerJson(_pc, 'Desk PC')]);
      await _hint(tester);
      await tap('files-review');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(link.reviewing, isFalse);
      link.stage([file]);
      await settle(tester);
      expect(link.staged, [file]);
      expect(link.reviewing, isTrue);
      await tap('remove-$file');
      expect(link.staged, isEmpty);
      expect(find.byKey(const Key('devices-list')), findsOneWidget);
      expect(api.calls.where((op) => op.startsWith('link_send')), isEmpty);
      await finish(tester);
    },
  );

  /// The folder for received files follows the picker, and a canceled
  /// picker or a folder Rust refuses leaves the one in use.
  testWidgets('received files go to the folder the user picks', (tester) async {
    const channel = MethodChannel('isthmus/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? picked;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickFolder');
      return picked;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final api = FakeIsthmusApi();
    await pumpApp(tester, api, page: AppPage.devices);
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await settle(tester);
    }

    final reset = find.byKey(const Key('devices-receive-default'));
    await tap('devices-receive-dir');
    expect(api.calls.where((op) => op.startsWith('link_receive')), isEmpty);
    expect(reset, findsNothing);
    picked = '/Volumes/Disk/收件';
    await tap('devices-receive-dir');
    expect(find.textContaining('/Volumes/Disk/收件'), findsOneWidget);
    api.failing['link_receive_dir_set'] = 'IO';
    picked = '/private';
    await tap('devices-receive-dir');
    expect(find.text('Could not use this folder'), findsOneWidget);
    expect(find.textContaining('/Volumes/Disk/收件'), findsOneWidget);
    api.failing.clear();
    await tap('devices-receive-default');
    expect(find.textContaining('/Users/someone/Downloads'), findsOneWidget);
    expect(reset, findsNothing);
    await finish(tester);
  });

  /// A device the network hides is asked by the address the user types, and
  /// trying again asks at that address: there is no id to ask by yet.
  testWidgets('a device is added by its address and tried again', (
    tester,
  ) async {
    final api = FakeIsthmusApi();
    await pumpApp(tester, api, page: AppPage.devices);
    await tapInList(
      tester,
      find.byKey(const Key('devices-add-address')),
      list: 'devices-list',
    );
    final pair = find.byKey(const Key('address-pair'));
    final field = find.byKey(const Key('address-field'));
    for (final wrong in [
      '',
      '192.168.1',
      'desk.local',
      '10.0.0.2:0',
      '::1',
      '127.0.0.1',
      '255.255.255.255',
    ]) {
      await tester.enterText(field, wrong);
      await tester.pump();
      expect(tester.widget<ButtonStyleButton>(pair).onPressed, isNull);
    }
    await tester.enterText(field, ' 192。168。1。20：5000 ');
    await tester.pump();
    api.link = linkJson(
      pairing: {
        'role': 'outgoing',
        'peerId': null,
        'peerName': '192.168.1.20:5000',
        'peerOs': 'other',
        'address': '192.168.1.20:5000',
        'stage': 'failed',
        'failure': 'unreachable',
      },
    );
    await tester.tap(pair);
    await settle(tester);
    expect(api.calls, contains('link_pair_address 192.168.1.20:5000'));
    expect(find.textContaining('Nothing answered'), findsOneWidget);
    api.calls.clear();
    await tester.tap(find.byKey(const Key('pairing-retry')));
    await settle(tester);
    expect(api.calls, contains('link_pair_address 192.168.1.20:5000'));
    // Whoever answers there is trusted only once this user compared.
    api.link = linkJson(
      pairing: {
        'role': 'outgoing',
        'peerId': _pc,
        'peerName': 'Desk PC',
        'peerOs': 'windows',
        'address': '192.168.1.20:5000',
        'code': '482913',
        'needsAccept': true,
        'stage': 'confirm',
      },
    );
    await _hint(tester);
    expect(find.text('482 913'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pairing-accept')));
    await settle(tester);
    expect(api.calls, contains('link_pair_accept'));
    await finish(tester);
  });

  testWidgets(
    'an explicit recipient never switches when devices change',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = FakeIsthmusApi(
        link: linkJson(
          peers: [peerJson(_pc, 'Desk PC'), peerJson(_laptop, 'Laptop')],
        ),
      );
      await pumpApp(
        tester,
        api,
        page: AppPage.devices,
        size: const Size(760, 560),
      );
      final link = _link(tester);
      link.stage([
        '/tmp/a.txt',
        '/tmp/a-very-long-name-that-cannot-fit-in-a-column.mov',
      ]);
      await settle(tester);
      await tester.tap(find.byKey(const Key('files-list')));
      await settle(tester);
      await tester.tap(
        find.byKey(
          const Key(
            'remove-/tmp/a-very-long-name-that-cannot-fit-in-a-column.mov',
          ),
        ),
      );
      await settle(tester);
      Future<void> choose(String id) async {
        await tester.tap(find.byKey(const Key('files-recipient')));
        await settle(tester);
        await tester.tap(find.byKey(Key('recipient-$id')));
        await settle(tester);
      }

      expect(link.recipient, isNull);
      await choose(_laptop);
      expect(link.recipient, _laptop);
      api.link = linkJson(
        peers: [
          peerJson(_laptop, 'Laptop', online: false),
          peerJson(_pc, 'Desk PC'),
        ],
      );
      await _hint(tester);
      expect(find.text('Offline'), findsOneWidget);
      expect(await link.sendStaged(_laptop), isFalse);
      expect(await link.sendStaged(_pc), isFalse);
      api.link = linkJson(peers: [peerJson(_pc, 'Desk PC')]);
      await _hint(tester);
      expect(await link.sendStaged(_pc), isFalse);
      await choose(_pc);
      expect(api.calls.where((op) => op.startsWith('link_send')), isEmpty);
      await tester.tap(find.byKey(const Key('peer-send-$_pc')));
      await settle(tester);
      expect(api.calls, contains('link_send $_pc /tmp/a.txt'));
      await finish(tester);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('an offline device cannot be sent to', (tester) async {
    final api = FakeIsthmusApi(
      link: linkJson(peers: [peerJson(_pc, 'Desk PC', online: false)]),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    _link(tester).stage(['/Users/me/a.txt']);
    await settle(tester);
    expect(find.text('Offline'), findsOneWidget);
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const Key('peer-send-$_pc')))
          .onPressed,
      isNull,
    );
    await finish(tester);
  });

  testWidgets('a version 1 device pairs with the code typed here', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        peers: [peerJson(_laptop, 'Laptop', paired: false, os: 'macos')],
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    await tapInList(
      tester,
      find.byKey(const Key('peer-pair-$_laptop')),
      list: 'devices-list',
    );
    expect(api.calls, contains('link_pair $_laptop'));

    api.link = linkJson(
      peers: [peerJson(_laptop, 'Laptop', paired: false, os: 'macos')],
      pairing: {
        'role': 'outgoing',
        'peerId': _laptop,
        'peerName': 'Laptop',
        'peerOs': 'macos',
        'stage': 'code',
      },
    );
    await _hint(tester);
    expect(find.text('Enter the code shown on Laptop'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('pairing-code-field')),
      '123 456',
    );
    await tester.tap(find.byKey(const Key('pairing-submit')));
    await settle(tester);
    expect(api.calls, contains('link_pair_code 123456'));
    await finish(tester);
  });

  testWidgets('a pairing request shows its code until declined', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        pairing: {
          'role': 'incoming',
          'peerId': _pc,
          'peerName': 'Desk PC',
          'peerOs': 'windows',
          'code': '482913',
          'stage': 'code',
        },
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    expect(find.text('Desk PC wants to pair'), findsOneWidget);
    expect(find.text('482 913'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pairing-cancel')));
    await settle(tester);
    expect(api.calls, contains('link_pair_cancel'));
    await finish(tester);
  });

  testWidgets('a request from a current device is one click to accept', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        pairing: {
          'role': 'incoming',
          'peerId': _pc,
          'peerName': 'Desk PC',
          'peerOs': 'windows',
          'code': '482913',
          'stage': 'confirm',
        },
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    expect(find.text('Desk PC wants to pair'), findsOneWidget);
    expect(find.text('482 913'), findsOneWidget, reason: 'shown to compare');
    expect(find.byKey(const Key('pairing-code-field')), findsNothing);
    // macOS must never try to start editing a displayed code when it changes.
    final code = tester.getSemantics(find.byKey(const Key('pairing-code')));
    expect(code.flagsCollection.isTextField, isFalse);
    expect(code.label, contains('482 913'));
    await tester.tap(find.byKey(const Key('pairing-accept')));
    await settle(tester);
    expect(api.calls, contains('link_pair_accept'));
    await finish(tester);
  });

  testWidgets('the asking device shows the same code and waits', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        pairing: {
          'role': 'outgoing',
          'peerId': _pc,
          'peerName': 'Desk PC',
          'peerOs': 'windows',
          'code': '482913',
          'stage': 'confirm',
        },
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    expect(find.text('Accept on Desk PC'), findsOneWidget);
    expect(find.text('482 913'), findsOneWidget);
    expect(find.byKey(const Key('pairing-accept')), findsNothing);
    expect(find.byKey(const Key('pairing-code-field')), findsNothing);
    await finish(tester);
  });

  testWidgets('a retrying transfer says why, where, and in the system words', (
    tester,
  ) async {
    Map<String, Object?> retry(int attempt, String detail) => linkJson(
      peers: [peerJson(_pc, 'Desk PC')],
      transfers: [
        transferJson(
          't1',
          state: 'retrying',
          retry: {
            'attempt': attempt,
            'reason': 'stalled',
            'path': 'lan',
            'interface': 'en1',
            'detail': detail,
          },
        ),
      ],
    );
    final api = FakeIsthmusApi(link: retry(2, 'nothing moved for 10 s'));
    await pumpApp(tester, api, page: AppPage.devices);
    await tester.scrollUntilVisible(
      find.byKey(const Key('transfer-detail-t1')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('devices-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      find.textContaining('Retry 2: Local network en1 went quiet'),
      findsOneWidget,
    );
    expect(find.text('nothing moved for 10 s'), findsOneWidget);
    // Trigger a value change on the same visible transfer. The Mac bridge
    // must still receive a static label after each retry.
    for (final attempt in [3, 4]) {
      final message = 'connection reset on attempt $attempt';
      api.link = retry(attempt, message);
      await _link(tester).refresh();
      await tester.pump();
      final detail = tester.getSemantics(
        find.byKey(const Key('transfer-detail-t1')),
      );
      expect(detail.flagsCollection.isTextField, isFalse);
      expect(detail.label, contains(message));
    }
    await finish(tester);
  });

  testWidgets('the clipboard switch turns sharing off', (tester) async {
    final api = FakeIsthmusApi();
    await pumpApp(tester, api, page: AppPage.devices);
    await tapInList(
      tester,
      find.byKey(const Key('clipboard-switch')),
      list: 'devices-list',
    );
    expect(api.calls, contains('link_clipboard_set false'));
    await finish(tester);
  });

  testWidgets('a Mac that asks before reading offers Allow', (tester) async {
    final api = FakeIsthmusApi(link: linkJson(clipboardAccess: 'ask'));
    await pumpApp(tester, api, page: AppPage.devices);
    await tapInList(
      tester,
      find.byKey(const Key('clipboard-allow')),
      list: 'devices-list',
    );
    expect(find.byKey(const Key('clipboard-access-note')), findsOneWidget);
    expect(api.calls, contains('clipboard_request_access'));
    await finish(tester);
  });

  testWidgets('a wrong code says so and the pairing can be tried again', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        pairing: {
          'role': 'outgoing',
          'peerId': _laptop,
          'peerName': 'Laptop',
          'peerOs': 'macos',
          'stage': 'failed',
          'failure': 'wrongCode',
        },
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    expect(
      find.text(
        'The code did not match. Try again: a new code shows each time.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('pairing-retry')));
    await settle(tester);
    expect(api.calls, contains('link_pair $_laptop'));
    await finish(tester);
  });

  testWidgets('transfers show their path, and received files can be shown', (
    tester,
  ) async {
    final api = FakeIsthmusApi(
      link: linkJson(
        peers: [peerJson(_pc, 'Desk PC')],
        transfers: [
          transferJson('t-run'),
          transferJson(
            't-in',
            direction: 'receive',
            state: 'done',
            name: 'Photos',
            done: 2000000,
            savedTo: '/Users/someone/Downloads/Photos',
          ),
          transferJson('t-fail', state: 'failed', failure: 'disk'),
        ],
      ),
    );
    await pumpApp(tester, api, page: AppPage.devices);
    await tester.scrollUntilVisible(
      find.byKey(const Key('transfer-t-fail')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('devices-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      find.text('500 KB of 2.0 MB · 1.5 MB/s · Direct cable'),
      findsOneWidget,
    );
    expect(
      find.text('The other computer could not save the files'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('transfer-reveal-t-in')));
    await tester.tap(find.byKey(const Key('transfer-cancel-t-run')));
    await tester.tap(find.byKey(const Key('transfers-clear')));
    await settle(tester);
    expect(
      api.calls,
      containsAllInOrder([
        'link_reveal t-in',
        'link_transfer_cancel t-run',
        'link_transfers_clear',
      ]),
    );
    await finish(tester);
  });

  testWidgets('file sharing held by another copy says so', (tester) async {
    final api = FakeIsthmusApi()
      ..failing['link_status'] = ErrorCode.anotherInstance;
    await pumpApp(tester, api, page: AppPage.devices);
    expect(find.byKey(const Key('devices-unavailable')), findsOneWidget);
    expect(
      find.textContaining('Another Isthmus on this computer is sharing files'),
      findsOneWidget,
    );
    await finish(tester);
  });

  group('LinkStore', () {
    /// A receive that finishes is announced once, not again on every read
    /// after it, and not for one already done at the first read.
    test('announces a finished receive once', () async {
      final api = FakeIsthmusApi(
        link: linkJson(
          transfers: [
            transferJson('old', direction: 'receive', state: 'done'),
            transferJson('new', direction: 'receive'),
          ],
        ),
      );
      final store = LinkStore(api: api);
      final received = <String>[];
      store.onReceived = (transfer) => received.add(transfer.id);
      await store.refresh();
      api.link = linkJson(
        transfers: [
          transferJson('old', direction: 'receive', state: 'done'),
          transferJson('new', direction: 'receive', state: 'done'),
        ],
      );
      await store.refresh();
      await store.refresh();
      expect(received, ['new']);
      store.dispose();
    });

    /// An incoming pairing is announced when its code first shows, so the
    /// app can bring the window up, and not on every progress read.
    test('announces a pairing request when its code appears', () async {
      final api = FakeIsthmusApi();
      final store = LinkStore(api: api);
      var asked = 0;
      store.onPairingRequest = (_) => asked++;
      await store.refresh();
      api.link = linkJson(
        pairing: {
          'role': 'incoming',
          'peerId': _pc,
          'peerName': 'Desk PC',
          'code': '000111',
          'stage': 'code',
        },
      );
      await store.refresh();
      api.link = {
        ...api.link,
        'transfers': [transferJson('t')],
      };
      await store.refresh();
      expect(asked, 1);
      store.dispose();
    });

    /// Each copy that crosses is announced once, by its serial, not on
    /// every read after it.
    test('announces each copy that crosses once', () async {
      final api = FakeIsthmusApi();
      final store = LinkStore(api: api);
      final copies = <String>[];
      store.onClipboard = (event) => copies.add(event.preview);
      await store.refresh();
      Map<String, Object?> copy(int serial, String preview) => {
        'enabled': true,
        'last': {
          'serial': serial,
          'direction': 'receive',
          'peers': ['Desk PC'],
          'chars': 5,
          'preview': preview,
        },
      };
      api.link = linkJson(clipboard: copy(1, 'hello'));
      await store.refresh();
      api.link = {
        ...linkJson(clipboard: copy(1, 'hello')),
        'transfers': [transferJson('t')],
      };
      await store.refresh();
      api.link = linkJson(clipboard: copy(2, 'world'));
      await store.refresh();
      expect(copies, ['hello', 'world']);
      store.dispose();
    });

    /// A send that fails keeps the files waiting, so nothing is lost.
    test('a failed send keeps the files waiting', () async {
      final api = FakeIsthmusApi(
        link: linkJson(peers: [peerJson(_pc, 'Desk PC')]),
      )..failing['link_send'] = ErrorCode.unavailable;
      final failures = <String>[];
      final store = LinkStore(
        api: api,
        onFailure: (_, error) => failures.add(error.code),
      );
      await store.refresh();
      store.stage(['/a']);
      expect(await store.sendStaged(_pc), isFalse);
      expect(store.staged, ['/a']);
      expect(failures, [ErrorCode.unavailable]);
      api.failing.remove('link_send');
      expect(await store.sendStaged(_pc), isTrue);
      expect(store.staged, isEmpty);
      store.dispose();
    });
  });

  /// A newer library's values read as something this app can show.
  test('a snapshot with values from a later version still reads', () {
    final status = LinkStatus.fromJson({
      ...linkJson(
        peers: [
          peerJson(_pc, 'PC', os: 'haiku', routes: ['satellite']),
        ],
        transfers: [transferJson('t', state: 'paused', failure: 'gremlins')],
      ),
      'clipboard': true,
    });
    expect(status.peers.single.os, PeerOs.other);
    expect(status.peers.single.routes, [PathKind.lan]);
    expect(status.transfers.single.state, TransferState.connecting);
    expect(status.transfers.single.failure, TransferFailure.other);
    expect(formatBytes(1536000), '1.5 MB');
    expect(baseName(r'C:\Users\me\Trip'), 'Trip');
  });
}
