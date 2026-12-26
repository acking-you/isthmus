import 'dart:math' as math;

import 'package:isthmus_ui/src/common/format_bytes.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/pages/devices/file_preview_art.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/copyable_text.dart';
import 'package:material_ui/material_ui.dart';

/// Name and size stay outside the image so even a white photo is readable.
/// The full path is available in list view and on hover in either layout.
class FileTile extends StatefulWidget {
  FileTile({
    required this.path,
    required this.previews,
    required this.single,
    required this.grid,
    required this.onRemove,
  }) : super(key: ValueKey(path));
  final String path;
  final PreviewCache previews;
  final bool single;
  final bool grid;
  final VoidCallback? onRemove;

  @override
  State<FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<FileTile> {
  // The widget key ties this state to one path for its entire lifetime.
  late final String path;
  late final Future<FilePreview> preview;

  @override
  void initState() {
    super.initState();
    path = widget.path;
    preview = widget.previews.acquire(path);
  }

  @override
  void dispose() {
    widget.previews.release(path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final grid = widget.grid;
    final single = widget.single;
    final name = baseName(path);
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && dot < name.length - 1 && name.length - dot <= 10
        ? name.substring(dot + 1).toLowerCase()
        : '';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = context.l10n;
    final remove = IconButton(
      key: ValueKey('remove-$path'),
      tooltip: text.devicesRemoveStaged,
      padding: EdgeInsets.zero,
      onPressed: widget.onRemove,
      icon: const Icon(AppIcons.close, size: AppIconSize.inline),
    );
    return FutureBuilder<FilePreview>(
      future: preview,
      builder: (context, snapshot) {
        final info = snapshot.data ?? const FilePreview();
        final kind = info.folder
            ? text.filesFolder
            : ext.isEmpty
            ? text.filesFile
            : ext.toUpperCase();
        final description = [
          kind,
          if (info.bytes != null) formatBytes(info.bytes!),
        ].join('  ·  ');
        final art = FilePreviewArt(
          info: info,
          ext: ext,
          single: single,
          grid: grid,
        );
        final label = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: single
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 3),
            Text(
              grid ? description : '$description  ·  $path',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        );
        return Tooltip(
          message: path,
          waitDuration: const Duration(milliseconds: 600),
          child: Padding(
            padding: EdgeInsets.only(bottom: grid ? 0 : 8),
            child: Material(
              color: raisedCardColor(scheme),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kPanelRadius),
                side: BorderSide(color: raisedCardEdge(scheme)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('inspect-$path'),
                mouseCursor: clickable,
                onTap: () => _inspect(context, name, ext),
                child: !grid
                    ? Row(
                        children: [
                          const SizedBox(width: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(kControlRadius),
                            child: SizedBox.square(dimension: 48, child: art),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: label),
                          remove,
                          const SizedBox(width: 6),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                art,
                                if (!single)
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Material(
                                      color: raisedCardColor(scheme)
                                          .withValues(alpha: 0.94),
                                      shape: const CircleBorder(),
                                      child: SizedBox.square(
                                        dimension: 28,
                                        child: remove,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: single ? 18 : 12,
                              vertical: single ? 16 : 11,
                            ),
                            child: Row(
                              children: [
                                Expanded(child: label),
                                if (single) remove,
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  // Identical or truncated names need an unambiguous check before sending.
  // Stay in the draft and never launch the file or its associated app.
  void _inspect(BuildContext context, String name, String ext) {
    showDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return Dialog(
          key: const Key('file-details'),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 640,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: math.min(
                      360,
                      MediaQuery.sizeOf(context).height * 0.52,
                    ),
                    child: FutureBuilder<FilePreview>(
                      future: preview,
                      builder: (context, snapshot) => FilePreviewArt(
                        info: snapshot.data ?? const FilePreview(),
                        ext: ext,
                        single: true,
                        grid: true,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CopyableText(
                                name,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              CopyableText(
                                path,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: context.l10n.close,
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            AppIcons.close,
                            size: AppIconSize.button,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
