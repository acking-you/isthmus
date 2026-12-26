/// Connected keyboards and mice (`crates/isthmus-input/src/device.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// What a device is to Isthmus (`DeviceKind`). [unknown] is a kind this build
/// cannot name; such a device is not listed.
enum DeviceKind {
  keyboard,
  mouse,
  trackpad,
  unknown;

  static DeviceKind parse(Object? raw) => switch (raw) {
    'keyboard' => DeviceKind.keyboard,
    'mouse' => DeviceKind.mouse,
    'trackpad' => DeviceKind.trackpad,
    _ => DeviceKind.unknown,
  };
}

/// Where a keyboard's modifiers sit (`Layout`).
enum Layout {
  mac,
  pc;

  static Layout parse(Object? raw) => raw == 'mac' ? Layout.mac : Layout.pc;
}

/// How sure layout detection is (`Confidence`).
enum Confidence {
  low,
  medium,
  high;

  static Confidence parse(Object? raw) => switch (raw) {
    'high' => Confidence.high,
    'medium' => Confidence.medium,
    _ => Confidence.low,
  };
}

/// A device for the keyboard and mouse pages (`DeviceEntry`, with `Device`
/// flattened into it).
class DeviceEntry {
  const DeviceEntry({
    required this.id,
    required this.kind,
    required this.name,
    this.manufacturer = '',
    this.transport = '',
    this.builtIn = false,
    this.detectedLayout = Layout.pc,
    this.layoutConfidence = Confidence.medium,
    this.viaKvm = false,
    this.hasModeSwitch = false,
    this.connected = true,
    this.layout = Layout.pc,
    this.applied = false,
  });

  factory DeviceEntry.fromJson(Map<String, Object?> json) => DeviceEntry(
    id: jsonString(json['id']),
    kind: DeviceKind.parse(json['kind']),
    name: jsonString(json['name']),
    manufacturer: jsonString(json['manufacturer']),
    transport: jsonString(json['transport']),
    builtIn: jsonBool(json['builtIn'], false),
    detectedLayout: Layout.parse(json['detectedLayout']),
    layoutConfidence: Confidence.parse(json['layoutConfidence']),
    viaKvm: jsonBool(json['viaKvm'], false),
    hasModeSwitch: jsonBool(json['hasModeSwitch'], false),
    connected: jsonBool(json['connected'], true),
    layout: Layout.parse(json['layout']),
    applied: jsonBool(json['applied'], false),
  );

  /// The stable device id settings entries are keyed by.
  final String id;
  final DeviceKind kind;
  final String name;
  final String manufacturer;

  /// `USB`, `Bluetooth`, `SPI`, …
  final String transport;
  final bool builtIn;
  final Layout detectedLayout;
  final Confidence layoutConfidence;

  /// A KVM switch's emulated device: the one behind it is unknown.
  final bool viaKvm;

  /// A keyboard with a Mac/Windows mode in its firmware (Keychron and
  /// others): its layout is the mode it is in, which it never tells macOS.
  final bool hasModeSwitch;

  /// Connected now; a remembered device with settings is listed while away.
  final bool connected;

  /// The layout in effect: the user's choice, else the detected one.
  final Layout layout;

  /// Isthmus's mapping or pointer speed is on its services now.
  final bool applied;
}
