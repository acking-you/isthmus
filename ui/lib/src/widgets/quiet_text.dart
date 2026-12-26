import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// A quiet line of help, in the small body style and the quiet color.
class QuietText extends StatelessWidget {
  const QuietText(this.text, {super.key, this.maxLines});

  final String text;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: quietText(theme.colorScheme),
      ),
    );
  }
}
