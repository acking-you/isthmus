/// Hints that something changed in Rust.
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// What a change hint says went stale (`Change`). [unknown] is a kind this
/// build cannot name, read as "something changed".
enum ChangeKind {
  status,
  devices,
  settings,
  frontApp,

  /// File sharing: re-read `link_status`.
  link,

  /// The translator: re-read `translate_status`.
  translate,
  unknown;

  static ChangeKind parse(Object? raw) => switch (raw) {
    'status' => ChangeKind.status,
    'devices' => ChangeKind.devices,
    'settings' => ChangeKind.settings,
    'frontApp' => ChangeKind.frontApp,
    'link' => ChangeKind.link,
    'translate' => ChangeKind.translate,
    _ => ChangeKind.unknown,
  };
}

/// A change hint from Rust: identity, not state. The receiver re-reads
/// through the normal calls, so a dropped or coalesced hint costs nothing.
class Change {
  const Change(this.kind, {this.seq = 0});

  factory Change.fromJson(Map<String, Object?> json) =>
      Change(ChangeKind.parse(json['kind']), seq: jsonInt(json['seq'], 0));

  final ChangeKind kind;

  /// Rust's counter, increasing with each hint.
  final int seq;
}
