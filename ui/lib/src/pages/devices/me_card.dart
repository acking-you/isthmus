import 'package:flutter/services.dart'
    show PlatformException, MissingPluginException;
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/app_toast.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The port every Isthmus listens on unless it is taken (`DEFAULT_PORT`).
const _usualPort = 47821;

/// This device: its name (renameable), where others reach it, and where
/// received files go.
class MeCard extends StatelessWidget {
  const MeCard({super.key, required this.link, required this.status});

  final LinkStore link;
  final LinkStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final me = status.me;
    return GroupCard(
      key: const Key('devices-me'),
      title: l10n.devicesThisDevice,
      icon: peerOsIcon(me.os),
      trailing: TextButton.icon(
        key: const Key('devices-rename'),
        onPressed: () => _rename(context),
        icon: const Icon(AppIcons.rename, size: AppIconSize.inline),
        label: Text(l10n.devicesRename),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(me.name, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (me.paths.isEmpty) QuietText(l10n.devicesNoAddress),
              for (final path in me.paths)
                _PathChip(
                  icon: pathIcon(path.kind),
                  label:
                      '${pathLabel(l10n, path.kind)} · ${path.interface} · '
                      // The port only where another computer has to type it.
                      '${path.address}${me.port == _usualPort ? '' : ':${me.port}'}',
                ),
            ],
          ),
          const SizedBox(height: 10),
          QuietText(l10n.devicesReceiveTo(status.receiveDir), maxLines: 2),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('devices-receive-dir'),
                onPressed: () => _chooseReceiveDir(context),
                icon: const Icon(AppIcons.folderOpen, size: AppIconSize.inline),
                label: Text(l10n.devicesReceiveChange),
              ),
              if (status.receiveDirChosen)
                TextButton(
                  key: const Key('devices-receive-default'),
                  onPressed: link.setReceiveDir,
                  child: Text(l10n.devicesReceiveDefault),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _chooseReceiveDir(BuildContext context) async {
    try {
      final path = await LocalFiles.pickFolder();
      if (path != null) await link.setReceiveDir(path);
      return;
    } on PlatformException {
      // Do not log the platform's error text: it can name the path.
    } on MissingPluginException {
      // An older host has no picker for one folder.
    }
    if (context.mounted) {
      showToast(
        context,
        context.l10n.devicesReceivePickError,
        kind: ToastKind.error,
      );
    }
  }

  Future<void> _rename(BuildContext context) async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: status.me.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.devicesRenameTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('devices-rename-field'),
              controller: controller,
              autofocus: true,
              maxLength: 63,
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
            QuietText(l10n.devicesRenameHint),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('devices-rename-save'),
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(l10n.devicesSave),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.trim().isNotEmpty && name != status.me.name) {
      await link.rename(name.trim());
    }
  }
}

/// A small pill: an icon and a line.
class _PathChip extends StatelessWidget {
  const _PathChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: softWash(scheme, strength: 1.2),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
