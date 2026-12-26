/// How apps are classed and which shortcut groups a rule turns off
/// (`crates/isthmus-input/src/{settings,context}.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// How an app is treated (`AppClass`). Unknown reads as [standard], as in
/// Rust.
enum AppClass {
  standard,
  terminal,
  nativeCtrl,
  passthrough;

  static AppClass parse(Object? raw) => switch (raw) {
    'terminal' => AppClass.terminal,
    'nativeCtrl' => AppClass.nativeCtrl,
    'passthrough' => AppClass.passthrough,
    _ => AppClass.standard,
  };
}

/// The shortcut groups the event tap translates (`ShortcutGroups` fields).
/// [key] is the JSON field name.
enum ShortcutGroup {
  editing('editing'),
  navigation('navigation'),
  windows('windows'),
  startMenu('startMenu'),
  system('system'),
  inputSource('inputSource'),
  appFixes('appFixes'),
  terminal('terminal');

  const ShortcutGroup(this.key);

  final String key;
}

/// The user's class for one app (`AppRule`).
class AppRule {
  const AppRule({required this.bundleId, required this.appClass});

  factory AppRule.fromJson(Map<String, Object?> json) => AppRule(
    bundleId: jsonString(json['bundleId']),
    appClass: AppClass.parse(json['class']),
  );

  /// A bundle identifier, or a prefix ending in `*`.
  final String bundleId;
  final AppClass appClass;
}
