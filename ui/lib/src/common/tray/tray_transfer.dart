import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/format_bytes.dart';
import 'package:isthmus_ui/src/ffi/models.dart';

/// The menu bar and tray's line for what is being sent or received, or empty
/// when nothing is. The figure comes first, so it survives a tooltip cut
/// short. Several transfers show what is left rather than a percentage, which
/// would jump back each time one of them finishes.
String trayTransferLine(AppLocalizations l10n, LinkStatus? status) {
  final active = [
    for (final transfer in status?.transfers ?? const <TransferEntry>[])
      if (!transfer.state.finished) transfer,
  ];
  if (active.isEmpty) return '';
  if (active.length > 1) {
    final left = active.fold(0, (sum, t) => sum + t.totalBytes - t.doneBytes);
    // In steps of a hundredth, so the menu is not rebuilt at every hint.
    final total = active.fold(0, (sum, t) => sum + t.totalBytes);
    final hundredths = total <= 0 ? 0 : (left * 100 / total).ceil();
    final rounded = total * hundredths ~/ 100;
    return l10n.trayTransfers(formatBytes(rounded), active.length);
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

/// A name that fits a menu and Windows' 127-unit tooltip: one line of at
/// most 32 UTF-16 units, never cut inside a character.
String _short(String name) {
  final line = name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
  if (line.length <= 32) return line;
  var end = 0;
  for (final character in line.characters) {
    if (end + character.length > 31) break;
    end += character.length;
  }
  return '${line.substring(0, end)}…';
}
