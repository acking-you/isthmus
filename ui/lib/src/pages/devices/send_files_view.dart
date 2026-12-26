import 'dart:math' as math;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/pages/devices/add_files_button.dart';
import 'package:isthmus_ui/src/pages/devices/file_tile.dart';
import 'package:isthmus_ui/src/pages/devices/layout_buttons.dart';
import 'package:isthmus_ui/src/pages/devices/recipient_bar.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The file review takes the whole sheet. Only the files scroll, so the
/// recipient and Send remain visible even with thousands of paths.
class SendFilesView extends StatefulWidget {
  const SendFilesView({super.key, required this.link, this.controller});
  final LinkStore link;
  final ScrollController? controller;

  @override
  State<SendFilesView> createState() => _SendFilesViewState();
}

class _SendFilesViewState extends State<SendFilesView> {
  final _previews = PreviewCache();
  bool _grid = true;

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final text = context.l10n;
    final files = link.staged;
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context);
    final large = scale.scale(14) > 20;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): link.showDevices,
      },
      child: Focus(
        autofocus: true,
        child: PageFrame(
          key: const Key('files-review-page'),
          leading: IconButton(
            key: const Key('files-back'),
            tooltip: text.filesBack,
            onPressed: link.showDevices,
            icon: const Icon(AppIcons.back, size: AppIconSize.nav),
          ),
          title: text.devicesDropTitle,
          actions: [
            AddFilesButton(link: link, compact: large),
            const SizedBox(width: 4),
            if (large)
              IconButton(
                key: const Key('devices-staged-clear'),
                tooltip: text.devicesClearStaged,
                icon: const Icon(AppIcons.delete, size: AppIconSize.button),
                onPressed: link.preparingFor == null ? link.clearStaged : null,
              )
            else
              TextButton(
                key: const Key('devices-staged-clear'),
                onPressed: link.preparingFor == null ? link.clearStaged : null,
                child: Text(text.devicesClearStaged),
              ),
          ],
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          text.filesCount(files.length),
                          if (!large)
                            link.preparingFor == null
                                ? text.filesDragMore
                                : text.filesPending,
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    LayoutButtons(
                      grid: _grid,
                      onChanged: (grid) => setState(() => _grid = grid),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(child: _files(context, files, scale)),
                const SizedBox(height: 16),
                RecipientBar(link: link),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _files(BuildContext context, List<String> files, TextScaler scale) {
    final single = _grid && files.length == 1;
    Widget tile(BuildContext context, int i) {
      final path = files[i];
      return FileTile(
        path: path,
        previews: _previews,
        single: single,
        grid: _grid,
        onRemove: widget.link.preparingFor == null
            ? () => widget.link.unstage(path)
            : null,
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final columns = (box.maxWidth / (138 + scale.scale(22))).floor().clamp(
          2,
          6,
        );
        final textHeight = scale.scale(42);
        return CustomScrollView(
          key: const Key('files-scroll'),
          controller: widget.controller,
          slivers: [
            if (single)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: math.max(box.maxHeight, 124 + textHeight),
                  child: tile(context, 0),
                ),
              )
            else if (_grid)
              SliverGrid.builder(
                itemCount: files.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 132 + textHeight,
                ),
                itemBuilder: tile,
              )
            else
              SliverFixedExtentList.builder(
                itemCount: files.length,
                itemExtent: 38 + textHeight,
                itemBuilder: tile,
              ),
          ],
        );
      },
    );
  }
}
