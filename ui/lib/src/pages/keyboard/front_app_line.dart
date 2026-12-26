import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// The app in front now, and how it is treated.
class FrontAppLine extends StatelessWidget {
  const FrontAppLine({super.key, required this.app});

  final FrontApp? app;

  @override
  Widget build(BuildContext context) {
    final app = this.app;
    if (app == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Row(
        children: [
          StatusDot(color: signalColor(scheme), size: 7),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${l10n.appRulesFront(app.label)} · ${classHint(l10n, app.appClass)}',
              key: const Key('keyboard-front-app'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
