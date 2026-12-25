import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/ffi/models.dart';

/// The menu bar and tray's line for what is being sent or received, or empty
/// when nothing is. The percentage comes first, so it survives a tooltip cut
/// short, and whole percents keep the menu from being rebuilt for every hint
/// of progress.
String trayTransferLine(AppLocalizations l10n, LinkStatus? status) {
  final active = [
    for (final transfer in status?.transfers ?? const <TransferEntry>[])
      if (!transfer.state.finished) transfer,
  ];
  if (active.isEmpty) return '';
  if (active.length > 1) {
    final total = active.fold(0, (sum, t) => sum + t.totalBytes);
    final done = active.fold(0, (sum, t) => sum + t.doneBytes);
    return l10n.trayTransfers(_percent(done, total), active.length);
  }
  final transfer = active.single;
  final percent = _percent(transfer.doneBytes, transfer.totalBytes);
  final name = _short(transfer.name);
  final peer = _short(transfer.peerName);
  if (transfer.state == TransferState.retrying) {
    return l10n.trayTransferRetrying(percent, name, peer);
  }
  return transfer.direction == TransferDirection.send
      ? l10n.trayTransferSending(percent, name, peer)
      : l10n.trayTransferReceiving(percent, name, peer);
}

/// Folders and empty files alone have no bytes to count.
int _percent(int done, int total) =>
    total <= 0 ? 0 : (done * 100 ~/ total).clamp(0, 100);

/// A name that fits a menu: one line of at most 32 characters.
String _short(String name) {
  final line = name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').characters;
  return line.length <= 32 ? '$line' : '${line.take(31)}…';
}
