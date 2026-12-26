import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Accessibility is missing: what still works, what does not, and the way
/// to grant it.
class PermissionPromptCard extends StatelessWidget {
  const PermissionPromptCard({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return NoticeCard(
      key: const Key('overview-permission'),
      color: cautionColor(Theme.of(context).colorScheme),
      icon: AppIcons.permission,
      title: l10n.permissionTitle,
      body: l10n.permissionBody,
      footnote: l10n.permissionPaneNote,
      actions: [
        FilledButton(
          key: const Key('overview-grant'),
          onPressed: store.requestPermission,
          child: Text(l10n.permissionGrant),
        ),
        OutlinedButton.icon(
          key: const Key('overview-open-accessibility'),
          onPressed: () => store.openSettingsPane(SettingsPane.accessibility),
          icon: const Icon(AppIcons.external, size: AppIconSize.inline),
          label: Text(l10n.permissionOpenSettings),
        ),
      ],
    );
  }
}
