import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The bar under the staged files: who receives them, and Send.
class RecipientBar extends StatelessWidget {
  const RecipientBar({super.key, required this.link});
  final LinkStore link;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final paired = link.status!.paired;
    final selected = paired.where((p) => p.id == link.recipient).firstOrNull;
    final busy = link.preparingFor != null;
    final available = selected != null && selected.online && link.error == null;
    final subtitle = switch (selected) {
      null when paired.isEmpty => text.filesNoDevices,
      null when !paired.any((p) => p.online) => text.filesNoConnection,
      null => text.filesOnline(paired.where((p) => p.online).length),
      _ when !available => text.peerOffline,
      PeerEntry(connection: final connection?) => text.peerConnectedVia(
        [pathLabel(text, connection.kind), ?connection.interface].join(' · '),
      ),
      _ => text.deviceConnected,
    };
    final canSwitch =
        !busy && (paired.length > 1 || (selected == null && paired.isNotEmpty));
    final picker = PopupMenuButton<String>(
      key: const Key('files-recipient'),
      enabled: canSwitch,
      tooltip: text.filesChoose,
      borderRadius: BorderRadius.circular(kRowRadius),
      onSelected: (id) => link.reviewFiles(peerId: id),
      itemBuilder: (context) => [
        for (final peer in paired)
          PopupMenuItem(
            key: Key('recipient-${peer.id}'),
            value: peer.id,
            enabled: peer.online,
            child: Row(
              children: [
                Icon(peerOsIcon(peer.os), size: AppIconSize.button),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    peer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                if (!peer.online)
                  Flexible(
                    child: Text(
                      text.peerOffline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else if (peer.id == selected?.id)
                  const Icon(AppIcons.check, size: AppIconSize.inline),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: available ? scheme.tertiaryContainer : softWash(scheme),
                borderRadius: BorderRadius.circular(kControlRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(
                  selected == null ? AppIcons.devices : peerOsIcon(selected.os),
                  color: available
                      ? signalColor(scheme)
                      : scheme.onSurfaceVariant,
                  size: AppIconSize.tile,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    selected?.name ??
                        (paired.isEmpty
                            ? text.filesRecipient
                            : text.filesChoose),
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  if (selected != null)
                    StatusChip(
                      color: available ? successColor(scheme) : scheme.outline,
                      label: subtitle,
                      filled: false,
                    )
                  else
                    QuietText(subtitle, maxLines: 1),
                ],
              ),
            ),
            if (canSwitch)
              const Icon(AppIcons.chevronDown, size: AppIconSize.inline),
          ],
        ),
      ),
    );
    final button = paired.isEmpty
        ? OutlinedButton(
            key: const Key('files-pair'),
            onPressed: link.showDevices,
            child: Text(text.filesPairDevice),
          )
        : FilledButton.icon(
            key: Key('peer-send-${selected?.id ?? "choose"}'),
            onPressed: available && !busy
                ? () => link.sendStaged(selected.id)
                : null,
            icon: const Icon(AppIcons.send, size: AppIconSize.inline),
            label: Text(
              busy ? text.peerPreparing : text.peerSend(link.stagedCount),
            ),
          );
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20;
    return RaisedSurface(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [picker, button],
              )
            : Row(
                children: [
                  Expanded(child: picker),
                  const SizedBox(width: 12),
                  button,
                  const SizedBox(width: 10),
                ],
              ),
      ),
    );
  }
}
