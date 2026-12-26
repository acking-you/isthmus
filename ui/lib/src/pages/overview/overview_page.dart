import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/pages/overview/another_instance_card.dart';
import 'package:isthmus_ui/src/pages/overview/hero_card.dart';
import 'package:isthmus_ui/src/pages/overview/issues_card.dart';
import 'package:isthmus_ui/src/pages/overview/permission_prompt_card.dart';
import 'package:isthmus_ui/src/pages/overview/status_card.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The one question this page answers: are Windows habits on, and is
/// anything in the way? The switch and the one-click preset come first; what
/// blocks them (another instance, a missing permission) sits right under
/// them; the details of what is running come last.
class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return PageFrame(
      title: context.l10n.navOverview,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final startError = store.startError;
          final issues = store.status.issues;
          return PageList(
            listKey: const Key('overview-list'),
            children: [
              if (store.anotherInstance) ...[
                const AnotherInstanceCard(),
                const SizedBox(height: 16),
              ] else if (startError != null) ...[
                NoticeCard(
                  key: const Key('overview-start-failed'),
                  color: Theme.of(context).colorScheme.error,
                  icon: AppIcons.error,
                  title: context.l10n.startFailedTitle,
                  body: startError.message,
                ),
                const SizedBox(height: 16),
              ],
              HeroCard(store: store),
              if (store.needsAccessibility) ...[
                const SizedBox(height: 16),
                PermissionPromptCard(store: store),
              ],
              const SizedBox(height: 16),
              StatusCard(status: store.status),
              if (issues.isNotEmpty) ...[
                const SizedBox(height: 16),
                IssuesCard(store: store, issues: issues),
              ],
            ],
          );
        },
      ),
    );
  }
}
