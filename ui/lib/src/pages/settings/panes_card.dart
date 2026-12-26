import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The System Settings panes Isthmus depends on, one click away.
class PanesCard extends StatelessWidget {
  const PanesCard({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GroupCard(
      title: l10n.systemSettingsTitle,
      icon: AppIcons.external,
      padding: const EdgeInsets.fromLTRB(18, 16, 10, 10),
      child: Column(
        children: [
          for (final (pane, label, icon) in [
            (
              SettingsPane.accessibility,
              l10n.paneAccessibility,
              AppIcons.permission,
            ),
            (SettingsPane.keyboard, l10n.paneKeyboard, AppIcons.keyboard),
            (SettingsPane.mouse, l10n.paneMouse, AppIcons.mouse),
          ])
            ListTile(
              key: Key('settings-pane-${pane.name}'),
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: Icon(icon, size: AppIconSize.button),
              title: Text(label),
              trailing: const Icon(AppIcons.external, size: AppIconSize.inline),
              onTap: () => store.openSettingsPane(pane),
            ),
        ],
      ),
    );
  }
}
