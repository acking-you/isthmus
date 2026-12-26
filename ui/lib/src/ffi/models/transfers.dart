/// Transfers of files between paired devices
/// (`crates/isthmus-link/src/status.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';
import 'package:isthmus_ui/src/ffi/models/peers.dart';

/// Which way a transfer goes (`Direction`).
enum TransferDirection {
  send,
  receive;

  static TransferDirection parse(Object? raw) =>
      raw == 'receive' ? TransferDirection.receive : TransferDirection.send;
}

/// Where a transfer is (`TransferState`). Unknown reads as [connecting].
enum TransferState {
  connecting,
  running,
  retrying,
  done,
  failed,
  canceled;

  static TransferState parse(Object? raw) => switch (raw) {
    'running' => TransferState.running,
    'retrying' => TransferState.retrying,
    'done' => TransferState.done,
    'failed' => TransferState.failed,
    'canceled' => TransferState.canceled,
    _ => TransferState.connecting,
  };

  bool get finished =>
      this == TransferState.done ||
      this == TransferState.failed ||
      this == TransferState.canceled;
}

/// Why a transfer failed (`TransferFailure`).
enum TransferFailure {
  notPaired,
  unreachable,
  lost,
  disk,
  source,
  refused,
  canceledByPeer,
  other;

  static TransferFailure parse(Object? raw) => switch (raw) {
    'notPaired' => TransferFailure.notPaired,
    'unreachable' => TransferFailure.unreachable,
    'lost' => TransferFailure.lost,
    'disk' => TransferFailure.disk,
    'source' => TransferFailure.source,
    'refused' => TransferFailure.refused,
    'canceledByPeer' => TransferFailure.canceledByPeer,
    _ => TransferFailure.other,
  };
}

/// One transfer (`TransferView`).
/// Why a transfer is trying again (`RetryReason`). [other] is a reason this
/// build cannot name.
enum RetryReason {
  stalled,
  lost,
  unreachable,
  busy,
  other;

  static RetryReason parse(Object? raw) => switch (raw) {
    'stalled' => RetryReason.stalled,
    'lost' => RetryReason.lost,
    'unreachable' => RetryReason.unreachable,
    'busy' => RetryReason.busy,
    _ => RetryReason.other,
  };
}

/// A transfer's latest trouble (`RetryView`): what it retries after, or
/// what its last attempt stopped on.
class TransferRetry {
  const TransferRetry({
    required this.attempt,
    required this.reason,
    this.path,
    this.interface,
    this.detail,
  });

  static TransferRetry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = raw.cast<String, Object?>();
    return TransferRetry(
      attempt: jsonInt(json['attempt'], 1),
      reason: RetryReason.parse(json['reason']),
      path: json['path'] == null ? null : PathKind.parse(json['path']),
      interface: json['interface'] is String
          ? json['interface'] as String
          : null,
      detail: json['detail'] is String ? json['detail'] as String : null,
    );
  }

  /// How many times it has started again since bytes last moved.
  final int attempt;
  final RetryReason reason;

  /// The path that failed, and its interface on this computer.
  final PathKind? path;
  final String? interface;

  /// The system's own words, when it gave any.
  final String? detail;
}

class TransferEntry {
  const TransferEntry({
    required this.id,
    required this.peerId,
    required this.peerName,
    required this.direction,
    required this.name,
    required this.files,
    required this.totalBytes,
    required this.doneBytes,
    required this.bytesPerSecond,
    required this.state,
    this.path,
    this.interface,
    this.failure,
    this.retry,
    this.savedTo,
    this.startedAt = 0,
  });

  factory TransferEntry.fromJson(Map<String, Object?> json) => TransferEntry(
    id: jsonString(json['id']),
    peerId: jsonString(json['peerId']),
    peerName: jsonString(json['peerName']),
    direction: TransferDirection.parse(json['direction']),
    name: jsonString(json['name']),
    files: jsonInt(json['files'], 0),
    totalBytes: jsonInt(json['totalBytes'], 0),
    doneBytes: jsonInt(json['doneBytes'], 0),
    bytesPerSecond: jsonInt(json['bytesPerSecond'], 0),
    state: TransferState.parse(json['state']),
    path: json['path'] == null ? null : PathKind.parse(json['path']),
    interface: json['interface'] is String ? json['interface'] as String : null,
    failure: json['failure'] == null
        ? null
        : TransferFailure.parse(json['failure']),
    retry: TransferRetry.fromJson(json['retry']),
    savedTo: json['savedTo'] is String ? json['savedTo'] as String : null,
    startedAt: jsonInt(json['startedAt'], 0),
  );

  final String id;
  final String peerId;
  final String peerName;
  final TransferDirection direction;

  /// The first item's name.
  final String name;

  /// How many files, folders not counted.
  final int files;
  final int totalBytes;
  final int doneBytes;
  final int bytesPerSecond;
  final TransferState state;

  /// The path the bytes take or last took, and its interface here.
  final PathKind? path;
  final String? interface;
  final TransferFailure? failure;

  /// Why it is retrying, or why its last attempt stopped.
  final TransferRetry? retry;

  /// Received: the one item, or the folder several landed in.
  final String? savedTo;

  /// Seconds since 1970.
  final int startedAt;

  /// From 0 to 1; an empty transfer is whole.
  double get progress =>
      totalBytes <= 0 ? 1 : (doneBytes / totalBytes).clamp(0.0, 1.0);
}
