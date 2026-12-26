/// Sharing the clipboard with paired devices
/// (`crates/isthmus-link/src/status.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';
import 'package:isthmus_ui/src/ffi/models/transfers.dart';

/// Sharing the clipboard with paired devices (`ClipboardView`).
class ClipboardInfo {
  const ClipboardInfo({required this.enabled, this.last});

  factory ClipboardInfo.fromJson(Map<String, Object?> json) => ClipboardInfo(
    // On unless the library says otherwise, as `link.json` has it.
    enabled: json['enabled'] != false,
    last: json['last'] is Map
        ? ClipboardEvent.fromJson(jsonMap(json['last']))
        : null,
  );

  final bool enabled;

  /// The latest copy that crossed, either way.
  final ClipboardEvent? last;
}

/// One copy that crossed to or from this computer (`ClipboardEvent`).
class ClipboardEvent {
  const ClipboardEvent({
    required this.serial,
    required this.direction,
    required this.peers,
    required this.chars,
    required this.preview,
  });

  factory ClipboardEvent.fromJson(Map<String, Object?> json) => ClipboardEvent(
    serial: jsonInt(json['serial'], 0),
    direction: TransferDirection.parse(json['direction']),
    peers: [for (final peer in jsonList(json['peers'])) '$peer'],
    chars: jsonInt(json['chars'], 0),
    preview: jsonString(json['preview']),
  );

  /// Rises with every copy.
  final int serial;
  final TransferDirection direction;

  /// Received: the device it came from. Sent: those it went to.
  final List<String> peers;
  final int chars;

  /// Its first line, shortened.
  final String preview;
}

/// Whether Isthmus may read this computer's clipboard without asking
/// (`clipboardAccess.access` in `link_status`). [ask] is macOS asking on
/// each read.
enum ClipboardAccess {
  allowed,
  ask,
  denied;

  static ClipboardAccess parse(Object? raw) => switch (raw) {
    'allowed' => ClipboardAccess.allowed,
    'ask' => ClipboardAccess.ask,
    _ => ClipboardAccess.denied,
  };
}

/// This computer's clipboard, as far as sharing it goes.
class ClipboardState {
  const ClipboardState({
    required this.supported,
    required this.access,
    this.blocked = 0,
  });

  static const unknown = ClipboardState(
    supported: false,
    access: ClipboardAccess.allowed,
  );

  factory ClipboardState.fromJson(Map<String, Object?> json) => ClipboardState(
    supported: json['supported'] == true,
    access: ClipboardAccess.parse(json['access']),
    blocked: jsonInt(json['blocked'], 0),
  );

  final bool supported;
  final ClipboardAccess access;

  /// Copies made here that were not shared for want of permission.
  final int blocked;

  @override
  bool operator ==(Object other) =>
      other is ClipboardState &&
      other.supported == supported &&
      other.access == access &&
      other.blocked == blocked;

  @override
  int get hashCode => Object.hash(supported, access, blocked);
}
