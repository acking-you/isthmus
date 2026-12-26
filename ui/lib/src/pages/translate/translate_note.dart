import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// A tinted note with what to do about it.
class TranslateNote extends StatelessWidget {
  const TranslateNote({
    super.key,
    required this.text,
    this.color,
    this.actions = const [],
  });

  final String text;

  /// The colour of what is wrong; none for a plain remark.
  final Color? color;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = this.color;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: color?.withValues(alpha: 0.13) ?? softWash(theme.colorScheme),
        borderRadius: BorderRadius.circular(kFieldRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (color != null) ...[
                StatusDot(color: color),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Semantics(
                  liveRegion: color != null,
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}
