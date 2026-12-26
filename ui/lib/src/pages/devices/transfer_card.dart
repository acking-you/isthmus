import 'dart:io' show Platform;

import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/format_bytes.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/copyable_text.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// One transfer: which way, with whom, how far, how fast, over which path.
class TransferCard extends StatelessWidget {
  const TransferCard({super.key, required this.link, required this.transfer});

  final LinkStore link;
  final TransferEntry transfer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sending = transfer.direction == TransferDirection.send;
    final who = sending
        ? l10n.transferTo(transfer.peerName)
        : l10n.transferFrom(transfer.peerName);
    final size =
        '${l10n.transferFiles(transfer.files)} · '
        '${formatBytes(transfer.totalBytes)}';
    final path = transfer.path;
    final where = path == null
        ? null
        : [pathLabel(l10n, path), ?transfer.interface].join(' ');
    final retry = transfer.retry;
    final line = switch (transfer.state) {
      TransferState.connecting => l10n.transferConnecting,
      TransferState.running => [
        l10n.transferProgress(
          formatBytes(transfer.doneBytes),
          formatBytes(transfer.totalBytes),
        ),
        if (transfer.bytesPerSecond > 0)
          l10n.transferSpeed(formatBytes(transfer.bytesPerSecond)),
        ?where,
      ].join(' · '),
      TransferState.retrying when retry == null => l10n.transferRetrying,
      TransferState.retrying =>
        sending
            ? l10n.transferRetryingSend(retry!.attempt, _reason(l10n, retry))
            : l10n.transferRetryingReceive(
                transfer.peerName,
                _reason(l10n, retry!),
              ),
      TransferState.done => [
        l10n.transferDone,
        size,
        if (path != null) pathLabel(l10n, path),
      ].join(' · '),
      TransferState.canceled => l10n.transferCanceled,
      TransferState.failed => [
        transfer.failure == TransferFailure.disk && !sending
            ? l10n.transferFailDiskHere
            : _failure(l10n, transfer.failure),
        if (retry != null) _reason(l10n, retry),
      ].join(': '),
    };
    // The system's own words, for whoever needs to know why.
    final detail =
        transfer.state == TransferState.retrying ||
            transfer.state == TransferState.failed
        ? retry?.detail
        : null;
    final color = switch (transfer.state) {
      TransferState.done => successColor(scheme),
      TransferState.failed => scheme.error,
      TransferState.canceled => scheme.outline,
      TransferState.retrying => cautionColor(scheme),
      TransferState.connecting || TransferState.running => signalColor(scheme),
    };
    final active = !transfer.state.finished;
    final canReveal =
        transfer.direction == TransferDirection.receive &&
        transfer.state == TransferState.done;
    return ListCard(
      key: Key('transfer-${transfer.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                sending ? AppIcons.outgoing : AppIcons.incoming,
                size: AppIconSize.button,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      transfer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    QuietText('$who · $size', maxLines: 1),
                  ],
                ),
              ),
              if (canReveal)
                TextButton(
                  key: Key('transfer-reveal-${transfer.id}'),
                  onPressed: () => link.reveal(transfer.id),
                  child: Text(
                    Platform.isWindows
                        ? l10n.transferRevealExplorer
                        : l10n.transferRevealFinder,
                  ),
                ),
              if (active)
                IconButton(
                  key: Key('transfer-cancel-${transfer.id}'),
                  tooltip: l10n.cancel,
                  onPressed: () => link.cancelTransfer(transfer.id),
                  icon: const Icon(AppIcons.close, size: AppIconSize.inline),
                ),
            ],
          ),
          if (active) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(kControlRadius),
                // Retrying holds the real fraction: the transfer carries on
                // from there, nothing is lost.
                child: LinearProgressIndicator(
                  value: transfer.state == TransferState.connecting
                      ? null
                      : transfer.progress,
                  minHeight: 5,
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          StatusChip(color: color, label: line, filled: false),
          if (detail != null) ...[
            const SizedBox(height: 4),
            CopyableText(
              detail,
              key: Key('transfer-detail-${transfer.id}'),
              maxLines: 2,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// What went wrong, in words: the path and its interface where it
  /// matters.
  static String _reason(AppLocalizations l10n, TransferRetry retry) {
    final path = retry.path;
    final where = path == null
        ? l10n.retryTheConnection
        : [pathLabel(l10n, path), ?retry.interface].join(' ');
    return switch (retry.reason) {
      RetryReason.stalled => l10n.retryStalled(where),
      RetryReason.lost => l10n.retryLost(where),
      RetryReason.unreachable => l10n.retryUnreachable,
      RetryReason.busy => l10n.retryBusy,
      RetryReason.other => l10n.transferRetrying,
    };
  }

  static String _failure(AppLocalizations l10n, TransferFailure? failure) =>
      switch (failure) {
        TransferFailure.notPaired => l10n.transferFailNotPaired,
        TransferFailure.unreachable => l10n.transferFailUnreachable,
        TransferFailure.lost => l10n.transferFailLost,
        TransferFailure.disk => l10n.transferFailDisk,
        TransferFailure.source => l10n.transferFailSource,
        TransferFailure.refused => l10n.transferFailRefused,
        TransferFailure.canceledByPeer => l10n.transferFailCanceledByPeer,
        TransferFailure.other || null => l10n.transferFailOther,
      };
}
