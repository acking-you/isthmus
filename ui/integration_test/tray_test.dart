/// Runs the desktop runner and Flutter view with fake services. On macOS
/// build with FLUTTER_XCODE_ISTHMUS_LOCAL_SUFFIX=-local to keep the test
/// separate from an installed app.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io' show Directory, File, Platform, Process;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:isthmus_ui/src/app.dart';
import 'package:isthmus_ui/src/desktop/system_notice.dart';
import 'package:isthmus_ui/src/desktop/tray/tray_service.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/window_chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart' show MenuItem;
import 'package:window_manager/window_manager.dart';

import '../test/fake_isthmus_api.dart';

/// A hidden desktop view need not draw frames. Wait on native state.
Future<void> _until(String what, Future<bool> Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!await ready()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Explorer's version 4 callback goes to this test's own HWND, including
/// the icon ID in the high word. No system mouse or keyboard input is sent.
Future<void> _trayEvent(int event) async {
  final send = DynamicLibrary.open('user32.dll')
      .lookupFunction<
        IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr),
        int Function(int, int, int, int)
      >('SendMessageW');
  const callback = 0x8001; // TrayIcon::kCallback
  const iconId = 1;
  send(await windowManager.getId(), callback, 0, (iconId << 16) | event);
}

/// A second executable must hand off before starting another Flutter app.
Future<void> _launchAgain() async {
  final second = await Process.start(
    Platform.resolvedExecutable,
    const [],
    environment: {'ISTHMUS_TEST_RELAUNCH': '1'},
  );
  final code = await second.exitCode.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      second.kill();
      fail('the second launch stayed running');
    },
  );
  expect(code, 0);
}

/// A minimized window on Windows can still have its visible bit set.
Future<bool> _shown() async =>
    await windowManager.isVisible() && !await windowManager.isMinimized();

/// Restoration must restart frames and the status refresh in the same app.
Future<void> _restored(WidgetTester tester, FakeIsthmusApi api) async {
  await _until('the main window to return', _shown);
  await _until('a fresh status', () async => api.calls.contains('status'));
  await _until(
    'frames to resume',
    () async => SchedulerBinding.instance.framesEnabled,
  );
  await tester.pump().timeout(const Duration(seconds: 5));
  expect(api.calls, isNot(contains('shutdown')));
}

/// Check both native window state and the content that must survive a close.
void main() {
  // If handoff regresses, never recursively launch the suite.
  if (Platform.environment.containsKey('ISTHMUS_TEST_RELAUNCH')) return;
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // A desktop accessibility client can first request semantics mid-test.
  // Enable them before Flutter counts handles, keeping the native request
  // stable while still checking for any handles leaked by the app.
  binding.platformDispatcher.semanticsEnabledTestValue = true;
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);

  testWidgets('closing and reopening keeps the desktop app responsive', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await windowManager.ensureInitialized();
    final ready = windowManager.waitUntilReadyToShow(isthmusWindowOptions);
    final prefs = AppPrefs();
    await prefs.setAutoCheckUpdates(false);
    // The native menu and tooltip also carry a transfer under way.
    final api = FakeIsthmusApi(
      link: linkJson(transfers: [transferJson('running', name: 'R&D 资料')]),
    );
    await tester.pumpWidget(
      IsthmusApp(
        api: api,
        changes: const Stream.empty(),
        prefs: prefs,
        windowReady: ready,
        pollInterval: null,
      ),
    );
    await _until(
      'the first launch',
      () async => prefs.onboarded && await _shown(),
    );
    await tester.pump();

    // Exercise the actual caption button on Windows and performClose on Mac.
    if (Platform.isWindows) {
      await tester.tap(find.byKey(const Key('caption-close')));
    } else {
      await windowManager.close();
    }
    await _until('the window to hide', () async => !await _shown());
    api.calls.removeWhere((op) => op == 'status');

    if (Platform.isWindows) {
      await SystemNotice.show(
        id: 'isthmus-test',
        title: 'Isthmus',
        body: 'Testing notification dismissal',
      );
      await _trayEvent(0x404); // NIN_BALLOONTIMEOUT
      expect(await _shown(), isFalse);
      await _trayEvent(0x202); // WM_LBUTTONUP
    } else {
      TrayService.instance.onTrayMenuItemClick(MenuItem(key: 'open'));
    }
    await _restored(tester, api);
    await tester.tap(find.byKey(const Key('nav-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('settings-list')), findsOneWidget);

    // On macOS a hidden window could miss a reopen request after a quick
    // minimize, restore and close. Keep the original process throughout.
    const macRounds = int.fromEnvironment(
      'ISTHMUS_MAC_REOPEN_ROUNDS',
      defaultValue: 3,
    );
    final rounds = Platform.isMacOS ? macRounds : 1;
    expect(rounds, greaterThan(0));
    for (var round = 1; round <= rounds; round++) {
      if (rounds > 1) debugPrint('Reopening the window ($round/$rounds)');
      // A second launch restores the same page, even after minimizing.
      await windowManager.minimize();
      await _until('minimization', windowManager.isMinimized);
      api.calls.removeWhere((op) => op == 'status');
      await _launchAgain();
      await _restored(tester, api);
      expect(find.byKey(const Key('settings-list')), findsOneWidget);

      // A display can disappear while the window is hidden. Give the window
      // a position beyond every current screen, as on a disconnected monitor.
      await windowManager.close();
      await _until('the second close', () async => !await _shown());
      final screens = [
        for (final display in await screenRetriever.getAllDisplays())
          (display.visiblePosition ?? Offset.zero) &
              (display.visibleSize ?? display.size),
      ];
      final desktop = screens.reduce((a, b) => a.expandToInclude(b));
      await windowManager.setPosition(
        desktop.centerRight + const Offset(200, 0),
      );
      api.calls.removeWhere((op) => op == 'status');
      if (Platform.isWindows) {
        await _trayEvent(0x405); // NIN_BALLOONUSERCLICK
      } else {
        await _launchAgain();
      }
      await _restored(tester, api);
      final bounds = await windowManager.getBounds();
      expect(screens.any(bounds.overlaps), isTrue, reason: 'offscreen $bounds');
      expect(find.byKey(const Key('settings-list')), findsOneWidget);
    }

    // Deliver a native drop while hidden, without posting mouse input or
    // touching the system clipboard. A late event after disabling the
    // corner must be ignored. A real selection still needs a recipient.
    await windowManager.close();
    await _until(
      'the window to hide before a drop',
      () async => !await _shown(),
    );
    api.calls.clear();
    const corner = MethodChannel('isthmus/drop_corner');
    final scratch = await Directory.systemTemp.createTemp('isthmus-draft-');
    addTearDown(() => scratch.delete(recursive: true));
    final dir = scratch.uri;
    // Exercise the real channel on both hosts, independently of the corner.
    const files = MethodChannel('isthmus/files');
    Future<Map<String, Object?>?> preview(String path) => files
        .invokeMapMethod<String, Object?>('preview', path)
        .timeout(const Duration(seconds: 15));
    final folder = await Directory.fromUri(dir.resolve('照片')).create();
    final photo = File.fromUri(folder.uri.resolve('example.png'));
    final image = await rootBundle.load('assets/tray/tray_icon@2x.png');
    await photo.writeAsBytes(
      image.buffer.asUint8List(image.offsetInBytes, image.lengthInBytes),
    );
    expect(await preview(folder.path), {'folder': true});
    final metadata = await preview(photo.path);
    expect(metadata?['folder'], isFalse);
    expect(metadata?['bytes'], image.lengthInBytes);
    // A Windows installation may not have a shell thumbnail provider.
    final thumbnail = metadata?['thumbnail'] as List<int>?;
    if (Platform.isMacOS || thumbnail != null) {
      expect(thumbnail!.take(4), [137, 80, 78, 71]);
    }
    expect(await preview(dir.resolve('missing.png').toFilePath()), isNull);
    final paths = [
      folder.path,
      dir.resolve('hello%20world.txt').toFilePath(),
      for (var i = 0; i < 36; i++) dir.resolve('demo-$i.pdf').toFilePath(),
    ];
    Future<void> drop(List<Object?> items) async {
      final message = corner.codec.encodeMethodCall(MethodCall('drop', items));
      await binding.defaultBinaryMessenger.handlePlatformMessage(
        corner.name,
        message,
        null,
      );
    }

    await prefs.setDropCorner(false);
    final restarted = AppPrefs();
    await restarted.load();
    expect(restarted.dropCorner, isFalse);
    await drop(paths);
    expect(await _shown(), isFalse);
    await prefs.setDropCorner(true);
    await drop([
      '',
      null,
      'https://example.org',
      'relative.txt',
      '${paths.first}\x00',
    ]);
    expect(await _shown(), isFalse);
    await drop([...paths, paths.first]);
    await _restored(tester, api);
    final review = find.byKey(const Key('files-scroll'));
    expect(review, findsOneWidget);
    final link = AppScope.of(tester.element(review)).store.link;
    expect(link.staged, paths);

    final scroll = tester.widget<CustomScrollView>(review).controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    final extra = dir.resolve('more.pdf').toFilePath();
    await drop([paths.first, extra]);
    await tester.pump();
    expect(link.staged, [...paths, extra]);
    expect(scroll.offset, 0);
    expect(api.calls.where((op) => op.startsWith('link_send')), isEmpty);
  }, skip: !Platform.isWindows && !Platform.isMacOS);
}
