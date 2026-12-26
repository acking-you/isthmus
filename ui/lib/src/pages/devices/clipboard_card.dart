import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/updates/update_installers.dart'
    show openInBrowser;
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Sharing the clipboard with paired devices: the switch, what last
/// crossed, and on a Mac what macOS needs to let Isthmus read it.
class ClipboardCard extends StatelessWidget {
  const ClipboardCard({super.key, required this.link, required this.info});

  final LinkStore link;
  final ClipboardInfo info;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = link.clipboard;
    final last = info.last;
    final needsMac =
        info.enabled &&
        state.supported &&
        state.access != ClipboardAccess.allowed;
    return GroupCard(
      key: const Key('devices-clipboard'),
      title: l10n.clipboardTitle,
      icon: AppIcons.clipboard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchRow(
            switchKey: const Key('clipboard-switch'),
            title: l10n.clipboardSwitch,
            subtitle: l10n.clipboardHint,
            value: info.enabled,
            onChanged: link.setClipboardSharing,
          ),
          if (info.enabled && last != null) ...[
            const SizedBox(height: 6),
            QuietText(
              last.direction == TransferDirection.receive
                  ? l10n.clipboardLastReceived(
                      last.peers.join(', '),
                      last.preview,
                    )
                  : l10n.clipboardLastSent(last.peers.join(', '), last.preview),
              maxLines: 2,
            ),
          ],
          if (needsMac) ...[
            const SizedBox(height: 10),
            Text(
              state.access == ClipboardAccess.denied
                  ? l10n.clipboardMacDenied
                  : l10n.clipboardMacAsk,
              key: const Key('clipboard-access-note'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cautionColor(theme.colorScheme),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (state.access == ClipboardAccess.ask)
                  FilledButton.tonal(
                    key: const Key('clipboard-allow'),
                    onPressed: link.requestClipboardAccess,
                    child: Text(l10n.clipboardAllow),
                  ),
                OutlinedButton.icon(
                  key: const Key('clipboard-settings'),
                  onPressed: () => openInBrowser(
                    Uri.parse(
                      'x-apple.systempreferences:com.apple.preference.security?Privacy',
                    ),
                  ),
                  icon: const Icon(AppIcons.external, size: AppIconSize.inline),
                  label: Text(l10n.clipboardOpenSettings),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
