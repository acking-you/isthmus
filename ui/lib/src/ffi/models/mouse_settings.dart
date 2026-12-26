/// Mouse and trackpad settings (`crates/isthmus-input/src/settings.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// A preset name, or neither (`ProfileStyle`).
enum ProfileStyle { windows, mac, custom }

/// How the pointer moves (`PointerMode`). Unknown reads as [system].
enum PointerMode {
  windows,
  system;

  static PointerMode parse(Object? raw) =>
      raw == 'windows' ? PointerMode.windows : PointerMode.system;
}

/// What a wheel mouse does (`MouseProfile`).
class MouseProfile {
  const MouseProfile({
    required this.reverseWheel,
    required this.linearWheel,
    required this.linesPerNotch,
    required this.pointer,
    required this.pointerSpeed,
    required this.sideButtons,
    required this.ctrlWheelZoom,
  });

  /// The fewest and most lines one wheel notch may scroll.
  static const int minLines = 1, maxLines = 12;

  /// Windows' pointer speed scale (Control Panel `MouseSensitivity`).
  static const int minSpeed = 1, maxSpeed = 20;

  /// Windows' defaults: the sixth of eleven speed notches, three lines.
  static const int windowsSpeed = 10, windowsLines = 3;

  static const windows = MouseProfile(
    reverseWheel: true,
    linearWheel: true,
    linesPerNotch: windowsLines,
    pointer: PointerMode.windows,
    pointerSpeed: windowsSpeed,
    sideButtons: true,
    ctrlWheelZoom: true,
  );

  static const mac = MouseProfile(
    reverseWheel: false,
    linearWheel: false,
    linesPerNotch: windowsLines,
    pointer: PointerMode.system,
    pointerSpeed: windowsSpeed,
    sideButtons: false,
    ctrlWheelZoom: false,
  );

  /// Missing fields take the Windows preset's value, as Rust's `Default`.
  factory MouseProfile.fromJson(Map<String, Object?> json) => MouseProfile(
    reverseWheel: jsonBool(json['reverseWheel'], windows.reverseWheel),
    linearWheel: jsonBool(json['linearWheel'], windows.linearWheel),
    linesPerNotch: jsonInt(
      json['linesPerNotch'],
      windowsLines,
    ).clamp(minLines, maxLines),
    pointer: json.containsKey('pointer')
        ? PointerMode.parse(json['pointer'])
        : windows.pointer,
    pointerSpeed: jsonInt(
      json['pointerSpeed'],
      windowsSpeed,
    ).clamp(minSpeed, maxSpeed),
    sideButtons: jsonBool(json['sideButtons'], windows.sideButtons),
    ctrlWheelZoom: jsonBool(json['ctrlWheelZoom'], windows.ctrlWheelZoom),
  );

  final bool reverseWheel;
  final bool linearWheel;
  final int linesPerNotch;
  final PointerMode pointer;
  final int pointerSpeed;
  final bool sideButtons;
  final bool ctrlWheelZoom;

  /// Written into [into], so a key a newer library added stays.
  void writeInto(Map<String, Object?> into) {
    into['reverseWheel'] = reverseWheel;
    into['linearWheel'] = linearWheel;
    into['linesPerNotch'] = linesPerNotch;
    into['pointer'] = pointer.name;
    into['pointerSpeed'] = pointerSpeed;
    into['sideButtons'] = sideButtons;
    into['ctrlWheelZoom'] = ctrlWheelZoom;
  }

  MouseProfile copyWith({
    bool? reverseWheel,
    bool? linearWheel,
    int? linesPerNotch,
    PointerMode? pointer,
    int? pointerSpeed,
    bool? sideButtons,
    bool? ctrlWheelZoom,
  }) => MouseProfile(
    reverseWheel: reverseWheel ?? this.reverseWheel,
    linearWheel: linearWheel ?? this.linearWheel,
    linesPerNotch: linesPerNotch ?? this.linesPerNotch,
    pointer: pointer ?? this.pointer,
    pointerSpeed: pointerSpeed ?? this.pointerSpeed,
    sideButtons: sideButtons ?? this.sideButtons,
    ctrlWheelZoom: ctrlWheelZoom ?? this.ctrlWheelZoom,
  );

  /// Which preset these values are, as `MouseProfile::style` decides: the
  /// numbers count only when the switch they tune is on.
  ProfileStyle get style {
    final isWindows =
        reverseWheel &&
        linearWheel &&
        linesPerNotch == windowsLines &&
        pointer == PointerMode.windows &&
        pointerSpeed == windowsSpeed &&
        sideButtons &&
        ctrlWheelZoom;
    final isMac =
        !reverseWheel &&
        !linearWheel &&
        pointer == PointerMode.system &&
        !sideButtons &&
        !ctrlWheelZoom;
    if (isWindows) return ProfileStyle.windows;
    if (isMac) return ProfileStyle.mac;
    return ProfileStyle.custom;
  }

  @override
  bool operator ==(Object other) =>
      other is MouseProfile &&
      other.reverseWheel == reverseWheel &&
      other.linearWheel == linearWheel &&
      other.linesPerNotch == linesPerNotch &&
      other.pointer == pointer &&
      other.pointerSpeed == pointerSpeed &&
      other.sideButtons == sideButtons &&
      other.ctrlWheelZoom == ctrlWheelZoom;

  @override
  int get hashCode => Object.hash(
    reverseWheel,
    linearWheel,
    linesPerNotch,
    pointer,
    pointerSpeed,
    sideButtons,
    ctrlWheelZoom,
  );
}

/// One mouse's own profile (`MouseDeviceSettings`).
class MouseDeviceSettings {
  const MouseDeviceSettings({
    required this.id,
    required this.name,
    required this.profile,
  });

  factory MouseDeviceSettings.fromJson(Map<String, Object?> json) =>
      MouseDeviceSettings(
        id: jsonString(json['id']),
        name: jsonString(json['name']),
        profile: MouseProfile.fromJson(jsonMap(json['profile'])),
      );

  final String id;
  final String name;
  final MouseProfile profile;
}
