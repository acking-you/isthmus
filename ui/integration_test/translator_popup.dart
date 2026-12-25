/// CI runs this entry point as a process of its own on both systems. The
/// popup is a second Flutter engine beside the main one: it has to come up
/// while the main window stays hidden, and quitting with it open has to end
/// cleanly, which only the parent process can tell.
library;

import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show AppExitType, Locale;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:isthmus_ui/src/translate/popup_app.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';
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
  runApp(const SizedBox.shrink());
  // A hidden window need not draw, so wait on native answers alone.
  await windowManager.hide();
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
  }
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}
