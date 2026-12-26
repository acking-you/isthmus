import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/pages/settings/about_card.dart';
import 'package:isthmus_ui/src/pages/settings/general_card.dart';
import 'package:isthmus_ui/src/pages/settings/panes_card.dart';
import 'package:isthmus_ui/src/pages/settings/restore_card.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The app itself: opening at login, keeping the computer awake, its
/// language, putting everything back and the System Settings panes it
/// depends on (on a Mac), and what it is, with its updates.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scope = AppScope.of(context);
    return PageFrame(
      title: l10n.navSettings,
      body: ListenableBuilder(
        listenable: Listenable.merge([scope.store, scope.prefs]),
        builder: (context, _) => PageList(
          listKey: const Key('settings-list'),
          children: [
            GeneralCard(store: scope.store, prefs: scope.prefs),
            const SizedBox(height: 16),
            if (hasInputPages) ...[
              RestoreCard(store: scope.store),
              const SizedBox(height: 16),
              PanesCard(store: scope.store),
              const SizedBox(height: 16),
            ],
            AboutCard(
              store: scope.store,
              prefs: scope.prefs,
              updates: scope.updates,
            ),
            const SizedBox(height: 16),
            GroupCard(
              key: const Key('settings-coming-next'),
              title: l10n.comingNextTitle,
              icon: AppIcons.comingNext,
              child: Text(
                l10n.comingNextBody,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
