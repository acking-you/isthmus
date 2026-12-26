import 'dart:io' show Directory, File, Platform, Process, ProcessStartMode, pid;

import 'package:flutter/foundation.dart';

/// The `.app` bundle this process runs from, three levels above the
/// executable. Outside a bundle (a test, `flutter run` on another system)
/// its path does not end in `.app`.
Directory get appBundle =>
    File(Platform.resolvedExecutable).parent.parent.parent;

/// The bundle's name without `.app`, as System Settings lists the app.
String get appBundleName => appBundle.uri.pathSegments
    .where((segment) => segment.isNotEmpty)
    .last
    .replaceAll(RegExp(r'\.app$'), '');

/// Starts a helper that waits for this process to end and opens [bundle]
/// again. Returns false when the helper could not be started, so the caller
/// does not quit into nothing.
Future<bool> startRelaunchHelper(String bundle) async {
  try {
    await Process.start('/bin/sh', [
      '-c',
      r'while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done; '
          r'/usr/bin/open "$2"',
      'isthmus-relaunch',
      '$pid',
      bundle,
    ], mode: ProcessStartMode.detached);
    return true;
  } catch (error) {
    debugPrint('Could not start the relaunch helper: $error');
    return false;
  }
}
