import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// One of the user's rules: the bundle id, its class, and a way to drop it.
class RuleCard extends StatelessWidget {
  const RuleCard({super.key, required this.store, required this.rule});

  final AppStore store;
  final AppRule rule;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = rule.bundleId;
    return ListCard(
      key: Key('keyboard-rule-$id'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              id,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono(fontSize: 12.5, color: scheme.onSurface),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: fieldFill(scheme),
              borderRadius: BorderRadius.circular(kControlRadius),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<AppClass>(
                key: Key('keyboard-rule-$id-class'),
                value: rule.appClass,
                isDense: true,
                borderRadius: BorderRadius.circular(kMenuRadius),
                style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
                icon: const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(AppIcons.chevronDown, size: AppIconSize.inline),
                ),
                items: [
                  for (final appClass in AppClass.values)
                    DropdownMenuItem(
                      value: appClass,
                      child: Text(className(l10n, appClass)),
                    ),
                ],
                onChanged: (appClass) {
                  if (appClass == null || appClass == rule.appClass) return;
                  store.update(
                    (s) => s.withAppRule(
                      AppRule(bundleId: id, appClass: appClass),
                    ),
                  );
                },
              ),
            ),
          ),
          IconButton(
            key: Key('keyboard-rule-$id-remove'),
            tooltip: l10n.appRulesRemove,
            onPressed: () => store.update((s) => s.withoutAppRule(id)),
            icon: const Icon(AppIcons.delete),
          ),
        ],
      ),
    );
  }
}
