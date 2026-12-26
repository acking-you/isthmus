import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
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
    final (icon, color) = switch (ext) {
      _ when info.folder => (AppIcons.folder, const Color(0xFFE5A137)),
      'mov' ||
      'mp4' ||
      'avi' ||
      'm4v' ||
      'mkv' ||
      'webm' => (AppIcons.movie, const Color(0xFF8864D8)),
      'png' ||
      'gif' ||
      'jpg' ||
      'jpeg' ||
      'heif' ||
      'heic' ||
      'bmp' ||
      'webp' ||
      'tiff' => (AppIcons.photo, const Color(0xFF398DDA)),
      'mp3' ||
      'wav' ||
      'aac' ||
      'm4a' ||
      'flac' => (AppIcons.audio, const Color(0xFFD25C95)),
      'zip' ||
      'gz' ||
      'tar' ||
      '7z' ||
      'rar' => (AppIcons.archive, const Color(0xFFCB8A3E)),
      'xls' ||
      'xlsx' ||
      'csv' ||
      'numbers' => (AppIcons.spreadsheet, const Color(0xFF349976)),
      'pdf' ||
      'ppt' ||
      'pptx' ||
      'key' => (AppIcons.document, const Color(0xFFDA5B54)),
      'rs' ||
      'dart' ||
      'json' ||
      'js' ||
      'ts' ||
      'py' => (AppIcons.code, const Color(0xFF408E98)),
      _ => (AppIcons.document, const Color(0xFF4585CE)),
    };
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
