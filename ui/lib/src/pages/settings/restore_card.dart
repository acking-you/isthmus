import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/app_toast.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Switch off and put every system change back, after asking.
class RestoreCard extends StatelessWidget {
  const RestoreCard({super.key, required this.store});

  final AppStore store;

  Future<void> _restore(BuildContext context) async {
    final l10n = context.l10n;
    final yes = await confirmDestructive(
      context,
      title: l10n.restoreConfirmTitle,
      body: l10n.restoreConfirmBody,
      action: l10n.restoreConfirmAction,
    );
    if (!yes) return;
    final done = await store.restore();
    if (done && context.mounted) {
      showToast(context, l10n.restoreDone, kind: ToastKind.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return GroupCard(
      title: l10n.restoreTitle,
      icon: AppIcons.restore,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.restoreBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('settings-restore'),
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: () => unawaited(_restore(context)),
            icon: const Icon(AppIcons.restore, size: AppIconSize.inline),
            label: Text(l10n.restoreAction),
          ),
        ],
      ),
    );
  }
}
