/// Renders the app with its real typefaces to PNGs, for looking at the
/// design without a Mac build. Opt-in: runs only when
/// `ISTHMUS_UI_PREVIEW_DIR` names a directory to write into. Chinese needs a
/// CJK face the test can load: `ISTHMUS_UI_PREVIEW_CJK` names a .ttf/.otf
/// (PingFang is a system collection a test cannot open).
///
/// ```sh
/// ISTHMUS_UI_PREVIEW_DIR=/tmp/isthmus flutter test test/preview_test.dart
/// ```
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show FontLoader, MethodChannel, rootBundle;
import 'package:flutter/widgets.dart'
    show Image, RepaintBoundary, Scrollable, SizedBox, precacheImage;
import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/desktop/drop_artwork.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/translate/popup_app.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';

import 'fake_isthmus_api.dart';
import 'fake_translator.dart';
import 'support.dart';

final String? _dir = Platform.environment['ISTHMUS_UI_PREVIEW_DIR'];
final String? _cjk = Platform.environment['ISTHMUS_UI_PREVIEW_CJK'];

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(appRootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Draws text asked for in a system face with a bundled one.
Future<void> _loadStandIn(String name, {bool noto = false}) async {
  final loader = FontLoader(name);
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    loader.addFont(
      rootBundle.load(
        noto
            ? 'assets/fonts/NotoSansSC-$weight.subset.ttf'
            : 'assets/fonts/GoogleSansFlex-$weight.ttf',
      ),
    );
  }
  await loader.load();
}

void main() {
  if (_dir == null) {
    test('previews are opt-in', () {}, skip: 'set ISTHMUS_UI_PREVIEW_DIR');
    return;
  }
  for (final lang in ['zh', 'en']) {
    testWidgets('preview pending files $lang', (tester) async {
      debugDisableShadows = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('isthmus/files');
      tester.platformDispatcher.platformBrightnessTestValue = lang == 'zh'
          ? ui.Brightness.dark
          : ui.Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      try {
        final png = await tester.runAsync(() async {
          await loadRealFonts(cjk: _cjk);
          final art = await dropArtwork(lookupAppLocalizations(Locale(lang)));
          for (final entry in art.entries) {
            await File('$_dir/${entry.key}-$lang.png')
                .writeAsBytes(entry.value);
          }
          return File(
            '../docs/assets/poster${lang == 'zh' ? '.zh-CN' : ''}.png',
          ).readAsBytes();
        });
        messenger.setMockMethodCallHandler(channel, (call) async {
          final path = call.arguments as String;
          if (path.endsWith('.mp4')) {
            return {'bytes': 86400123, 'thumbnail': png};
          }
          if (path.endsWith('/Photos')) return {'folder': true};
          return {'bytes': path.length * 17309};
        });
        const pc = '0123456789abcdef';
        final peers = [peerJson(pc, 'Desk PC', connection: 'lan')];
        final api = FakeIsthmusApi(link: linkJson(peers: peers));
        await pumpApp(tester, api, page: AppPage.devices, locale: Locale(lang));
        final link = AppScope.of(
          tester.element(find.byKey(const Key('devices-list'))),
        ).store.link;
        const folder = '/Demo';
        final movie = 'Isthmus${lang == 'zh' ? ' 功能演示' : ' demo'}.mp4';
        link.stage(['$folder/$movie']);
        await settle(tester);
        // The method codec decodes a fresh byte buffer. Wait for the exact
        // provider on the tile before capturing the frame.
        final thumbnail = find.descendant(
          of: find.byKey(const Key('files-scroll')),
          matching: find.byType(Image),
        );
        final image = tester.widget<Image>(thumbnail);
        await tester.runAsync(
          () => precacheImage(image.image, tester.element(thumbnail)),
        );
        await settle(tester);
        await _capture(tester, 'single-$lang');
        link.stage([
          '$folder/Photos',
          '$folder/Project brief.pdf',
          '$folder/Launch.zip',
          '$folder/Budget.xlsx',
          '$folder/intro.mp3',
          '$folder/main.dart',
        ]);
        await settle(tester);
        await _capture(tester, 'grid-$lang');
        await tester.tap(find.byKey(const Key('files-list')));
        await settle(tester);
        await _capture(tester, 'list-$lang');
        await tester.tap(find.byKey(Key('inspect-$folder/$movie')));
        await settle(tester);
        await _capture(tester, 'detail-$lang');
        await tester.tap(
          find.byTooltip(lookupAppLocalizations(Locale(lang)).close),
        );
        await settle(tester);
        api.link = linkJson(
          peers: peers,
          transfers: [
            {
              ...transferJson(
                'sent-1',
                name: movie,
                total: 94212000,
                done: 31448000,
              ),
              'files': 8,
              'path': 'lan',
            },
          ],
        );
        await tester.tap(find.byKey(const Key('peer-send-$pc')));
        await settle(tester);
        await _capture(tester, 'sending-$lang');
        await finish(tester);
      } finally {
        messenger.setMockMethodCallHandler(channel, null);
        debugDisableShadows = true;
      }
    });
  }
  // The translator's popup, Chinese in the light and English in the dark,
  // one picture for each thing it can say.
  for (final (locale, brightness, system) in [
    (const Locale('zh'), ui.Brightness.light, TargetPlatform.macOS),
    (const Locale('en'), ui.Brightness.dark, TargetPlatform.windows),
  ]) {
    testWidgets('preview popup ${locale.languageCode}', (tester) async {
      debugDisableShadows = false;
      debugDefaultTargetPlatformOverride = system;
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      tester.view.physicalSize = const Size(460, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      try {
        await tester.runAsync(() async {
          await loadRealFonts(cjk: _cjk);
          await _loadStandIn('Segoe UI');
          if (_cjk == null) await _loadStandIn('PingFang SC', noto: true);
        });
        final api = FakeIsthmusApi();
        final client = FakeTranslateClient();
        final host = FakePopupHost();
        await tester.pumpWidget(
          RepaintBoundary(
            key: appRootKey,
            child: TranslatorPopupApp(api: api, client: client, host: host),
          ),
        );
        const english =
            'Backpressure is how a slow consumer tells a fast producer to '
            'wait. Without it, the queue between them grows until memory '
            'runs out, and the crash shows up far from its cause.';
        const chinese =
            '背压是慢的消费者让快的生产者等一等的办法。没有它，两者之间的队列会一直变长，直到内存耗尽，而崩溃出现的地方往往离真正的原因很远。';
        PopupRequest request(
          String? text, {
          bool trusted = true,
          String app = 'com.example.reader',
        }) => PopupRequest(
          text: text,
          knownEmpty: true,
          editable: true,
          trusted: trusted,
          appId: app,
          appName: 'VS Code',
          locale: locale,
        );
        Future<void> shoot(String name) async {
          await tester.pumpAndSettle();
          await _capture(tester, 'popup-$name-${locale.languageCode}');
        }

        host.open(request(english, app: 'com.microsoft.VSCode'));
        await tester.pump();
        await shoot('waiting');
        client.last.add(chinese.substring(0, 40));
        await shoot('streaming');
        client.last.add(chinese.substring(40));
        client.last.close().ignore();
        await shoot('done');
        await tester.tap(find.byKey(const Key('popup-direction')));
        await shoot('menu');
        client.always = '背圧とは';
        await tester.tap(find.byKey(const Key('popup-into-ja')));
        await shoot('once');
        api.clipboard = const TakenText(
          text: english,
          access: ClipboardAccess.allowed,
        );
        host.open(request(null, trusted: false));
        await shoot('input');
        host.open(request(english * 60));
        await shoot('long');
        for (final kind in TranslateFailureKind.values) {
          if (kind == TranslateFailureKind.truncated) continue;
          client.failing.add(kind);
          api.translate = translateJson(
            settings: {
              'provider': 'custom',
              'custom': {'url': 'https://api.example.com/v1', 'model': 'small'},
              'vscodeAsked': true,
            },
          );
          host.open(request(english));
          await shoot('failed-${kind.name}');
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 20));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        debugDisableShadows = true;
      }
    });
  }
  // The Windows app in Chinese: its own caption buttons (drawn in Segoe
  // glyphs a Mac does not have, so they show as boxes here) and the
  // bundled Noto Sans SC.
  testWidgets('preview windows devices zh', (tester) async {
    debugDisableShadows = false;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.runAsync(() async {
        await loadRealFonts();
        // Segoe UI is not on a Mac: Google Sans Flex stands in for its
        // Latin, so only the Chinese is the bundled face under test.
        await _loadStandIn('Segoe UI');
      });
      await pumpApp(
        tester,
        busyApi(),
        page: AppPage.devices,
        locale: const Locale('zh'),
      );
      await _capture(tester, 'windows-devices-zh');
      await finish(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = true;
    }
  });
  for (final locale in [
    const Locale('en'),
    if (_cjk != null) const Locale('zh'),
  ]) {
    for (final page in AppPage.values) {
      testWidgets('preview ${page.name} ${locale.languageCode}', (
        tester,
      ) async {
        debugDisableShadows = false;
        try {
          await tester.runAsync(() => loadRealFonts(cjk: _cjk));
          await pumpApp(tester, busyApi(), page: page, locale: locale);
          await _capture(tester, '${page.name}-${locale.languageCode}');
          if (page == AppPage.devices) {
            await tester.scrollUntilVisible(
              find.byKey(const Key('transfer-t3')),
              300,
              scrollable: find
                  .descendant(
                    of: find.byKey(const Key('devices-list')),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            // A retrying transfer's bar never settles: pump, do not settle.
            await tester.pump(const Duration(milliseconds: 300));
            await _capture(tester, 'transfers-${locale.languageCode}');
          }
          if (page == AppPage.keyboard) {
            await tapInList(
              tester,
              find.byKey(const Key('keyboard-card-editing-expand')),
              list: 'keyboard-list',
            );
            await _capture(tester, 'shortcuts-${locale.languageCode}');
          }
          await finish(tester);
        } finally {
          debugDisableShadows = true;
        }
      });
    }
  }
}
