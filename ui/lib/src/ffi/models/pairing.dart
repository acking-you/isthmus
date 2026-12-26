/// Pairing with another device (`crates/isthmus-link/src/status.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';
import 'package:isthmus_ui/src/ffi/models/peers.dart';

/// Which side of a pairing this device is (`PairRole`).
enum PairRole {
  /// This device asked; the user types the other's code here.
  outgoing,

  /// The other device asked; this one shows the code.
  incoming;

  static PairRole parse(Object? raw) =>
      raw == 'incoming' ? PairRole.incoming : PairRole.outgoing;
}

/// Where a pairing is (`PairStage`). Unknown reads as [connecting].
enum PairStage {
  connecting,

  /// With a version 1 device: the code to type (outgoing) or show
  /// (incoming).
  code,

  /// Both devices show the same code; the incoming side accepts.
  confirm,
  verifying,
  paired,
  failed;

  static PairStage parse(Object? raw) => switch (raw) {
    'code' => PairStage.code,
    'confirm' => PairStage.confirm,
    'verifying' => PairStage.verifying,
    'paired' => PairStage.paired,
    'failed' => PairStage.failed,
    _ => PairStage.connecting,
  };

  bool get finished => this == PairStage.paired || this == PairStage.failed;
}

/// Why a pairing failed (`PairFailure`).
enum PairFailure {
  wrongCode,
  declined,
  unreachable,
  busy,
  canceled,
  timedOut,
  lost,
  mismatch,
  thisDevice,
  other;

  static PairFailure parse(Object? raw) => switch (raw) {
    'wrongCode' => PairFailure.wrongCode,
    'declined' => PairFailure.declined,
    'unreachable' => PairFailure.unreachable,
    'busy' => PairFailure.busy,
    'canceled' => PairFailure.canceled,
    'timedOut' => PairFailure.timedOut,
    'lost' => PairFailure.lost,
    'mismatch' => PairFailure.mismatch,
    'thisDevice' => PairFailure.thisDevice,
    _ => PairFailure.other,
  };
}

/// A pairing in progress or just finished (`PairingView`).
class PairingInfo {
  const PairingInfo({
    required this.role,
    required this.peerId,
    required this.peerName,
    required this.peerOs,
    this.address,
    this.code,
    this.needsAccept = false,
    required this.stage,
    this.failure,
  });

  factory PairingInfo.fromJson(Map<String, Object?> json) => PairingInfo(
    role: PairRole.parse(json['role']),
    peerId: jsonString(json['peerId']),
    peerName: jsonString(json['peerName']),
    peerOs: PeerOs.parse(json['peerOs']),
    address: json['address'] is String ? json['address'] as String : null,
    needsAccept: json['needsAccept'] == true,
    code: json['code'] is String ? json['code'] as String : null,
    stage: PairStage.parse(json['stage']),
    failure: json['failure'] == null
        ? null
        : PairFailure.parse(json['failure']),
  );

  final PairRole role;

  /// Empty until a device asked by its address answers.
  final String peerId;

  /// The device's name, or the address until it answers.
  final String peerName;
  final PeerOs peerOs;

  /// The address the user typed, when the device was asked by one.
  final String? address;

  /// The six digits, while this computer shows them.
  final String? code;

  /// Whether this computer's user has yet to say that the codes match: also
  /// when asking a device by its address.
  final bool needsAccept;
  final PairStage stage;
  final PairFailure? failure;
}
