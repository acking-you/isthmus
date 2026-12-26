/// The whole file-sharing status (`crates/isthmus-link/src/status.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/clipboard.dart';
import 'package:isthmus_ui/src/ffi/models/json.dart';
import 'package:isthmus_ui/src/ffi/models/pairing.dart';
import 'package:isthmus_ui/src/ffi/models/peers.dart';
import 'package:isthmus_ui/src/ffi/models/transfers.dart';

/// Everything about file sharing at one moment (`LinkStatus`). Two reads
/// compare equal when their JSON does, so a hint that changed nothing
/// redraws nothing.
class LinkStatus {
  LinkStatus._(this._json)
    : me = LinkMe.fromJson(jsonMap(_json['me'])),
      receiveDir = jsonString(_json['receiveDir']),
      receiveDirChosen = _json['receiveDirChosen'] == true,
      peers = [
        for (final peer in jsonList(_json['peers']))
          PeerEntry.fromJson(jsonMap(peer)),
      ],
      pairing = _json['pairing'] is Map
          ? PairingInfo.fromJson(jsonMap(_json['pairing']))
          : null,
      transfers = [
        for (final transfer in jsonList(_json['transfers']))
          TransferEntry.fromJson(jsonMap(transfer)),
      ],
      clipboard = ClipboardInfo.fromJson(jsonMap(_json['clipboard'])),
      clipboardAccess = _json['clipboardAccess'] is Map
          ? ClipboardState.fromJson(jsonMap(_json['clipboardAccess']))
          : ClipboardState.unknown;

  factory LinkStatus.fromJson(Map<String, Object?> json) => LinkStatus._(json);

  final Map<String, Object?> _json;
  final LinkMe me;

  /// Where received files go.
  final String receiveDir;

  /// Whether the user chose that folder; Downloads otherwise.
  final bool receiveDirChosen;

  /// Paired first, then online, then by name.
  final List<PeerEntry> peers;
  final PairingInfo? pairing;

  /// Newest first.
  final List<TransferEntry> transfers;

  /// Sharing the clipboard with paired devices.
  final ClipboardInfo clipboard;

  /// What this computer's clipboard allows.
  final ClipboardState clipboardAccess;

  List<PeerEntry> get paired => [
    for (final peer in peers)
      if (peer.paired) peer,
  ];

  List<PeerEntry> get nearby => [
    for (final peer in peers)
      if (!peer.paired) peer,
  ];

  @override
  bool operator ==(Object other) =>
      other is LinkStatus && jsonEquals(_json, other._json);

  @override
  int get hashCode => Object.hash(me.id, peers.length, transfers.length);
}
