/// Keyboard settings (`crates/isthmus-input/src/settings.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// How a keyboard behaves (`KeyboardStyle`). Unknown reads as [mac], which
/// changes nothing.
enum KeyboardStyle {
  windows,
  mac;

  static KeyboardStyle parse(Object? raw) =>
      raw == 'windows' ? KeyboardStyle.windows : KeyboardStyle.mac;
}

/// Which modifier row a keyboard has, when detection guesses wrong
/// (`LayoutChoice`). Unknown reads as [auto].
enum LayoutChoice {
  auto,
  mac,
  pc;

  static LayoutChoice parse(Object? raw) => switch (raw) {
    'mac' => LayoutChoice.mac,
    'pc' => LayoutChoice.pc,
    _ => LayoutChoice.auto,
  };
}

/// What the F1–F12 row sends (`FunctionKeys`). Unknown reads as [system].
enum FunctionKeys {
  standard,
  system;

  static FunctionKeys parse(Object? raw) =>
      raw == 'standard' ? FunctionKeys.standard : FunctionKeys.system;
}

/// One keyboard's own choices (`KeyboardDeviceSettings`).
class KeyboardDeviceSettings {
  const KeyboardDeviceSettings({
    required this.id,
    this.name = '',
    this.style = KeyboardStyle.windows,
    this.layout = LayoutChoice.auto,
    this.functionKeys = FunctionKeys.standard,
  });

  factory KeyboardDeviceSettings.fromJson(Map<String, Object?> json) =>
      KeyboardDeviceSettings(
        id: jsonString(json['id']),
        name: jsonString(json['name']),
        // The Rust default for a missing field is Windows and Standard.
        style: json.containsKey('style')
            ? KeyboardStyle.parse(json['style'])
            : KeyboardStyle.windows,
        layout: LayoutChoice.parse(json['layout']),
        functionKeys: json.containsKey('functionKeys')
            ? FunctionKeys.parse(json['functionKeys'])
            : FunctionKeys.standard,
      );

  final String id;

  /// The product name when the entry was made, for a keyboard that is not
  /// connected now.
  final String name;
  final KeyboardStyle style;
  final LayoutChoice layout;
  final FunctionKeys functionKeys;
}
