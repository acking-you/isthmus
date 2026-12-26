/// The input service's status (`crates/isthmus-input/src/{status,context}.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/app_rules.dart';
import 'package:isthmus_ui/src/ffi/models/json.dart';

/// A macOS privacy permission's state (`PermissionState`).
enum PermissionState {
  granted,
  denied,
  unknown;

  static PermissionState parse(Object? raw) => switch (raw) {
    'granted' => PermissionState.granted,
    'denied' => PermissionState.denied,
    _ => PermissionState.unknown,
  };
}

/// One event tap's state (`TapState`). Unknown reads as [failed].
enum TapState {
  running,
  off,
  needsPermission,
  failed;

  static TapState parse(Object? raw) => switch (raw) {
    'running' => TapState.running,
    'off' => TapState.off,
    'needsPermission' => TapState.needsPermission,
    _ => TapState.failed,
  };
}

/// How much of the HID event system Isthmus can reach (`HidBackend`).
enum HidBackend {
  full,
  limited,
  unavailable;

  static HidBackend parse(Object? raw) => switch (raw) {
    'full' => HidBackend.full,
    'limited' => HidBackend.limited,
    _ => HidBackend.unavailable,
  };
}

/// The mapping Windows-style keyboards have now (`HidProfile`).
enum HidProfile {
  windows,
  nativeCtrl,
  positions;

  static HidProfile parse(Object? raw) => switch (raw) {
    'windows' => HidProfile.windows,
    'nativeCtrl' => HidProfile.nativeCtrl,
    _ => HidProfile.positions,
  };
}

/// Per-app fixes inside the standard class (`AppTraits`).
class AppTraits {
  const AppTraits({
    this.browser = false,
    this.nativeSideButtons = false,
    this.vscode = false,
    this.office = false,
    this.finder = false,
  });

  factory AppTraits.fromJson(Map<String, Object?> json) => AppTraits(
    browser: jsonBool(json['browser'], false),
    nativeSideButtons: jsonBool(json['nativeSideButtons'], false),
    vscode: jsonBool(json['vscode'], false),
    office: jsonBool(json['office'], false),
    finder: jsonBool(json['finder'], false),
  );

  final bool browser;
  final bool nativeSideButtons;
  final bool vscode;
  final bool office;
  final bool finder;
}

/// An app as the UI shows it (`FrontApp`): the one in front, or one of the
/// running apps a rule can be made for.
class FrontApp {
  const FrontApp({
    required this.bundleId,
    required this.name,
    this.pid = 0,
    this.appClass = AppClass.standard,
    this.traits = const AppTraits(),
  });

  factory FrontApp.fromJson(Map<String, Object?> json) {
    final profile = jsonMap(json['profile']);
    return FrontApp(
      bundleId: jsonString(json['bundleId']),
      name: jsonString(json['name']),
      pid: jsonInt(json['pid'], 0),
      appClass: AppClass.parse(profile['class']),
      traits: AppTraits.fromJson(jsonMap(profile['traits'])),
    );
  }

  final String bundleId;
  final String name;
  final int pid;
  final AppClass appClass;
  final AppTraits traits;

  /// The name to show: the app's own, else its bundle id.
  String get label => name.isNotEmpty ? name : bundleId;
}

/// What kind of thing an [Issue] is.
enum IssueKind {
  karabinerActive,
  systemModifierKeys,
  foreignPointerTool,
  relaunchNeeded,
  restorePending,

  /// `settings.json` could not be read, so Isthmus runs with the defaults,
  /// switched off; the next save writes a fresh file and keeps the
  /// unreadable one aside.
  settingsUnreadable,
  unknown;

  static IssueKind parse(Object? raw) => switch (raw) {
    'karabinerActive' => IssueKind.karabinerActive,
    'systemModifierKeys' => IssueKind.systemModifierKeys,
    'foreignPointerTool' => IssueKind.foreignPointerTool,
    'relaunchNeeded' => IssueKind.relaunchNeeded,
    'restorePending' => IssueKind.restorePending,
    'settingsUnreadable' => IssueKind.settingsUnreadable,
    _ => IssueKind.unknown,
  };
}

/// Something the user should know about (`Issue`, tagged by `kind`).
class Issue {
  const Issue(this.kind, {this.device = '', this.name = '', this.count = 0});

  factory Issue.fromJson(Map<String, Object?> json) => Issue(
    IssueKind.parse(json['kind']),
    device: jsonString(json['device']),
    name: jsonString(json['name']),
    count: jsonInt(json['count'], 0),
  );

  final IssueKind kind;

  /// [IssueKind.systemModifierKeys]: the keyboard System Settings changes.
  final String device;

  /// [IssueKind.foreignPointerTool]: the other app.
  final String name;

  /// [IssueKind.restorePending]: how many changes wait to be put back.
  final int count;
}

/// The state of everything, for the overview (`Status`).
class Status {
  Status(this.json);

  /// What the app shows before Rust has answered once.
  static final Status initial = Status(const {});

  factory Status.fromJson(Map<String, Object?> json) => Status(json);

  /// The raw JSON, kept so two reads compare cheaply and exactly.
  final Map<String, Object?> json;

  String get version => jsonString(json['version']);
  bool get enabled => jsonBool(json['enabled'], false);

  /// Applying the settings now.
  bool get running => jsonBool(json['running'], false);

  /// Another Isthmus holds the instance lock, so this one changes nothing.
  bool get anotherInstance => jsonBool(json['anotherInstance'], false);

  PermissionState get accessibility =>
      PermissionState.parse(jsonMap(json['permissions'])['accessibility']);

  /// Before the first answer the permission is unknown, which must not show
  /// the permission card on a Mac that has granted it.
  bool get knowsAccessibility => jsonMap(json['permissions']).isNotEmpty;

  TapState get keyboardTap => json.containsKey('keyboardTap')
      ? TapState.parse(json['keyboardTap'])
      : TapState.off;

  TapState get mouseTap => json.containsKey('mouseTap')
      ? TapState.parse(json['mouseTap'])
      : TapState.off;

  bool get secureInput => jsonBool(json['secureInput'], false);

  HidBackend get hidBackend => jsonMap(json['hid']).containsKey('backend')
      ? HidBackend.parse(jsonMap(json['hid'])['backend'])
      : HidBackend.full;

  int get keyboardsMapped =>
      jsonInt(jsonMap(json['hid'])['keyboardsMapped'], 0);
  int get miceTuned => jsonInt(jsonMap(json['hid'])['miceTuned'], 0);

  FrontApp? get frontApp {
    final raw = json['frontApp'];
    return raw is Map ? FrontApp.fromJson(jsonMap(raw)) : null;
  }

  HidProfile get hidProfile => HidProfile.parse(json['hidProfile']);

  List<Issue> get issues => [
    for (final entry in jsonList(json['issues']))
      Issue.fromJson(jsonMap(entry)),
  ];

  @override
  bool operator ==(Object other) =>
      other is Status && jsonEquals(other.json, json);

  @override
  int get hashCode => Object.hashAllUnordered(json.keys);
}
