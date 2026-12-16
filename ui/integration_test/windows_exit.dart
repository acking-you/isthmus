/// Windows CI runs this entry point as a child process. Only its parent
/// can tell a successful required exit from a crash during native teardown.
library;

import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// Exercise the same Flutter exit path as Quit with the plugins loaded
/// and the main window hidden. Keep Rust and the user's settings untouched.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  runApp(const SizedBox.shrink());
  await WidgetsBinding.instance.endOfFrame;
  await windowManager.hide();
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}
