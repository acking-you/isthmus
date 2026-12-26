import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show AppExitType, Locale;

import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/common/update_proxy.dart';
import 'package:isthmus_ui/src/translate/popup_app.dart';
import 'package:isthmus_ui/src/translate/popup_host.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_isthmus_api.dart';
import '../test/fake_translator.dart';

const _translator = MethodChannel('isthmus/translator');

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
  // The main window keeps drawing, as it does under the user's eyes.
  runApp(
    MaterialApp(
      home: Material(
        child: Center(
          child: Column(
            children: [
              const LinearProgressIndicator(),
              for (var i = 0; i < 6; i++) const CircularProgressIndicator(),
            ],
          ),
        ),
      ),
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 1));
  await _translator.invokeMethod<String>('configure', {
    'code': null,
    'keptBy': <String>[],
    'context': PopupRequest.context(
      const Locale('en'),
      const UpdateProxy.direct(),
    ),
  });
  for (var round = 0; round < 3; round++) {
    if (await _translator.invokeMethod<bool>('open') != true) exit(4);
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}
