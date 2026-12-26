import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/updates/update_controller.dart';
import 'package:isthmus_ui/src/updates/update_dialog.dart';
import 'package:isthmus_ui/src/updates/update_proxy_dialog.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:material_ui/material_ui.dart';

/// Look for a newer release, or install the one a check found, and whether
/// to look on their own.
class UpdateRow extends StatelessWidget {
  const UpdateRow({super.key, required this.updates, required this.prefs});

  final UpdateController updates;
  final AppPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([updates, prefs]),
      builder: (context, _) {
        final release = updates.published;
        final offer = updates.newer && release != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: offer
                  ? FilledButton.tonalIcon(
                      key: const Key('settings-update'),
                      onPressed: () => showUpdateDialog(context, updates),
                      icon: const Icon(
                        AppIcons.update,
                        size: AppIconSize.inline,
                      ),
                      label: Text(l10n.updateTo('${release.version}')),
                    )
                  : OutlinedButton.icon(
                      key: const Key('settings-check-updates'),
                      onPressed: updates.busy
                          ? null
                          : () => showUpdateDialog(context, updates),
                      icon: const Icon(
                        AppIcons.update,
                        size: AppIconSize.inline,
                      ),
                      label: Text(l10n.checkForUpdates),
                    ),
            ),
            const SizedBox(height: 6),
            SwitchRow(
              switchKey: const Key('settings-auto-update'),
              title: l10n.autoCheckUpdates,
              subtitle: l10n.autoCheckUpdatesHint,
              value: prefs.autoCheckUpdates,
              onChanged: prefs.setAutoCheckUpdates,
            ),
            UpdateProxyTile(prefs: prefs),
          ],
        );
      },
    );
  }
}
