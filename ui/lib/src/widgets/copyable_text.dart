import 'package:material_ui/material_ui.dart';

/// Readable, selectable text that stays static text in the accessibility tree.
/// A SelectableText is a read-only text field. When its value changes, the
/// macOS bridge can send startEditing to an AXPlatformNodeCocoa and abort.
class CopyableText extends StatelessWidget {
  const CopyableText(this.text, {super.key, this.style, this.maxLines});

  final String text;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: Text(text, style: style, maxLines: maxLines),
  );
}
