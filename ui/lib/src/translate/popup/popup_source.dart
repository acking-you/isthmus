import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:material_ui/material_ui.dart';

/// The original, two lines of it.
class PopupSource extends StatelessWidget {
  const PopupSource(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(kPopupPad, 4, kPopupPad, 12),
          child: Text(
            // Two lines never show more, and a book takes long to lay out.
            text.length > 400 ? text.substring(0, 400) : text,
            key: const Key('popup-source'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              height: 1.55,
              color: quietText(theme.colorScheme),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: kPopupPad),
          child: Divider(height: 1),
        ),
      ],
    );
  }
}
