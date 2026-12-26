import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:material_ui/material_ui.dart';

/// What the card shows when no Liftgate was found: look again, or name a
/// service by hand.
class MissingLiftgate extends StatelessWidget {
  const MissingLiftgate({
    super.key,
    required this.onCustom,
    required this.onLook,
  });

  final VoidCallback onCustom;
  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.translateMissingTitle,
            style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.translateMissingBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const Key('translate-go-custom'),
                onPressed: onCustom,
                child: Text(l10n.translateGoCustom),
              ),
              OutlinedButton(
                key: const Key('translate-look-again'),
                onPressed: onLook,
                child: Text(l10n.translateLookAgain),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
