import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Choosing a peer from here returns to the draft for confirmation.
class PeerCard extends StatelessWidget {
  const PeerCard({super.key, required this.link, required this.peer});

  final LinkStore link;
  final PeerEntry peer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final connection = peer.connection;
    final (Color dot, String line) = peer.paired
        ? connection != null
              ? (
                  successColor(scheme),
                  l10n.peerConnectedVia(
                    [
                      pathLabel(l10n, connection.kind),
                      ?connection.interface,
                    ].join(' · '),
                  ),
                )
              : (scheme.outline, l10n.peerOffline)
        : (
            signalColor(scheme),
            l10n.peerSeenVia(
              peer.routes.map((kind) => pathLabel(l10n, kind)).join(' / '),
            ),
          );
    final staged = link.stagedCount;
    final Widget action;
    if (!peer.paired) {
      action = OutlinedButton.icon(
        key: Key('peer-pair-${peer.id}'),
        onPressed: link.status?.pairing?.stage.finished == false
            ? null
            : () => link.pair(peer.id),
        icon: const Icon(AppIcons.pair, size: AppIconSize.inline),
        label: Text(l10n.peerPair),
      );
    } else {
      final button = FilledButton.icon(
        key: Key('peer-send-${peer.id}'),
        onPressed: peer.online && staged > 0 && link.preparingFor == null
            ? () => link.reviewFiles(peerId: peer.id)
            : null,
        icon: const Icon(AppIcons.send, size: AppIconSize.inline),
        label: Text(
          link.preparingFor == peer.id
              ? l10n.peerPreparing
              : staged > 0
              ? l10n.filesChoosePeer
              : l10n.peerSend(0),
        ),
      );
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          staged == 0
              ? Tooltip(message: l10n.peerSendNeedsFiles, child: button)
              : button,
          PopupMenuButton<String>(
            key: Key('peer-menu-${peer.id}'),
            icon: const Icon(AppIcons.more, size: AppIconSize.button),
            onSelected: (_) => _unpair(context),
            itemBuilder: (context) => [
              PopupMenuItem(
                key: Key('peer-unpair-${peer.id}'),
                value: 'unpair',
                child: Row(
                  children: [
                    const Icon(AppIcons.unpair, size: AppIconSize.button),
                    const SizedBox(width: 10),
                    Text(l10n.peerUnpair),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    }
    return ListCard(
      key: Key('peer-${peer.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(
        children: [
          Icon(
            peerOsIcon(peer.os),
            size: AppIconSize.tile,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  peer.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                StatusChip(color: dot, label: line, filled: false),
              ],
            ),
          ),
          const SizedBox(width: 8),
          action,
        ],
      ),
    );
  }

  Future<void> _unpair(BuildContext context) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.peerUnpairTitle(peer.name)),
        content: Text(l10n.peerUnpairBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('peer-unpair-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.peerUnpair),
          ),
        ],
      ),
    );
    if (confirmed == true) await link.unpair(peer.id);
  }
}
