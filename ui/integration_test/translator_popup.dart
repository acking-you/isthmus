/// CI runs this entry point as a process of its own on both systems. The
/// popup is a second Flutter engine beside the main one: both have to draw at
/// the same time, the popup has to come up while the main window is hidden,
/// and quitting with it open has to end cleanly. Only the parent process can
/// tell a crash in any of these.
library;

import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show AppExitType, Locale;

import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/translate/popup_app.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/common/update_proxy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_isthmus_api.dart';
import '../test/fake_translator.dart';

const _translator = MethodChannel('isthmus/translator');

/// Opens the popup through the runner. No shortcut is taken from the
/// system, and nothing is read from other apps or the clipboard.
Future<void> main(List<String> arguments) async {
  if (arguments.contains(translatorPopupArgument)) {
    return runTranslatorPopup(
      api: FakeIsthmusApi(),
      client: FakeTranslateClient(),
    );
  }
  Timer(const Duration(seconds: 45), () => exit(2));
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  // The main window draws without a pause while the popup's engine starts.
  // On Windows, Flutter 3.50 crashes here (flutter/flutter#197347).
  runApp(
    const MaterialApp(
      home: Material(child: Center(child: CircularProgressIndicator())),
    ),
  );
  await windowManager.show();
  final state = await _translator.invokeMethod<String>('configure', {
    'code': null,
    'keptBy': <String>[],
    'context': PopupRequest.context(
      const Locale('en'),
      const UpdateProxy.direct(),
    ),
  });
  if (state != 'off') exit(3);
  // The first opening waits for the engine; the second finds it running.
  for (var round = 0; round < 2; round++) {
    if (await _translator.invokeMethod<bool>('open') != true) exit(4);
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  // A hidden window need not draw, so wait on native answers alone.
  await windowManager.hide();
  if (await _translator.invokeMethod<bool>('open') != true) exit(4);
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}
