import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/pages/devices/file_kind_art.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The picture for one staged file: its thumbnail when the system gave one,
/// otherwise an icon and color chosen by extension.
class FilePreviewArt extends StatelessWidget {
  const FilePreviewArt({
    super.key,
    required this.info,
    required this.ext,
    required this.single,
    required this.grid,
  });
  final FilePreview info;
  final String ext;
  final bool single;
  final bool grid;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color) = fileKindArt(ext, folder: info.folder);

    final preview = info.thumbnail;
    Widget fallback() => ColoredBox(
      color: Color.alphaBlend(
        color.withValues(alpha: 0.11),
        raisedCardColor(scheme),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            margin: EdgeInsets.all(!grid ? 2 : 12),
            width: !grid
                ? 36
                : single
                ? 108
                : 60,
            height: !grid
                ? 36
                : single
                ? 108
                : 60,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(
                !grid
                    ? 10
                    : single
                    ? 28
                    : 17,
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(color, Colors.white, 0.15)!,
                  Color.lerp(color, Colors.black, 0.16)!,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.22),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Icon(
              icon,
              color: Colors.white,
              size: !grid
                  ? 20
                  : single
                  ? 54
                  : 32,
            ),
          ),
        ),
      ),
    );
    if (preview == null) return fallback();
    return ColoredBox(
      color: scheme.surfaceContainer,
      child: Image.memory(
        preview,
        fit: single ? BoxFit.contain : BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}
