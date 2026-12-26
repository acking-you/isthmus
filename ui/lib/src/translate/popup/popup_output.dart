import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:material_ui/material_ui.dart';

/// The translation, with a caret in the signal colour while it is written.
class PopupOutput extends StatelessWidget {
  const PopupOutput({
    super.key,
    required this.text,
    required this.writing,
    required this.onSelected,
  });

  final String text;
  final bool writing;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPopupPad, 14, kPopupPad, 12),
      child: SizedBox(
        width: double.infinity,
        child: SelectionArea(
          onSelectionChanged: (content) => onSelected(content?.plainText ?? ''),
          child: Text.rich(
            key: const Key('popup-output'),
            TextSpan(
              text: text,
              children: [
                if (writing)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Container(
                      width: 2,
                      height: 17,
                      margin: const EdgeInsets.only(left: 2),
                      decoration: BoxDecoration(
                        color: signalColor(theme.colorScheme),
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
              ],
            ),
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
          ),
        ),
      ),
    );
  }
}
