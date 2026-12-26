import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Everything the user should know about, each in a sentence.
class IssuesCard extends StatelessWidget {
  const IssuesCard({super.key, required this.store, required this.issues});

  final AppStore store;
  final List<Issue> issues;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return GroupCard(
      key: const Key('overview-issues'),
      title: l10n.issuesTitle,
      icon: AppIcons.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, issue) in issues.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: StatusDot(color: cautionColor(scheme), size: 7),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          issueText(l10n, issue),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.5,
                          ),
                        ),
                        if (issue.kind == IssueKind.systemModifierKeys)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  store.openSettingsPane(SettingsPane.keyboard),
                              icon: const Icon(
                                AppIcons.external,
                                size: AppIconSize.inline,
                              ),
                              label: Text(l10n.issueOpenKeyboardSettings),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// An issue, explained.
String issueText(AppLocalizations l10n, Issue issue) => switch (issue.kind) {
  IssueKind.karabinerActive => l10n.issueKarabiner,
  IssueKind.systemModifierKeys => l10n.issueSystemModifierKeys(issue.device),
  IssueKind.foreignPointerTool => l10n.issueForeignPointerTool(issue.name),
  IssueKind.relaunchNeeded => l10n.issueRelaunchNeeded,
  IssueKind.restorePending => l10n.issueRestorePending(issue.count),
  IssueKind.settingsUnreadable => l10n.issueSettingsUnreadable,
  IssueKind.unknown => l10n.issueUnknown,
};
