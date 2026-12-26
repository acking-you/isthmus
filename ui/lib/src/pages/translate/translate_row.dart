import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:material_ui/material_ui.dart';

/// A name with a quiet line under it, and its control at the end, or under
/// both when the row is too narrow.
class TranslateRow extends StatelessWidget {
  const TranslateRow({
    super.key,
    required this.title,
    required this.child,
    this.hint,
  });

  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = this.hint;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.bodyMedium),
        if (hint != null) QuietText(hint),
      ],
    );
    final wide = MediaQuery.textScalerOf(context).scale(440);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= wide
            ? Row(
                children: [
                  Expanded(child: text),
                  const SizedBox(width: 14),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                    child: child,
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  text,
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: child,
                  ),
                ],
              ),
      ),
    );
  }
}
