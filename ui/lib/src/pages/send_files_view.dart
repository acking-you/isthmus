part of 'devices_page.dart';

/// The file review takes the whole sheet. Only the files scroll, so the
/// recipient and Send remain visible even with thousands of paths.
class _SendFilesView extends StatefulWidget {
  const _SendFilesView({required this.link, this.controller});
  final LinkStore link;
  final ScrollController? controller;

  @override
  State<_SendFilesView> createState() => _SendFilesViewState();
}

class _SendFilesViewState extends State<_SendFilesView> {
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
            _AddFiles(link: link, compact: large),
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
                    _LayoutButtons(
                      grid: _grid,
                      onChanged: (grid) => setState(() => _grid = grid),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(child: _files(context, files, scale)),
                const SizedBox(height: 16),
                _RecipientBar(link: link),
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
      return _FileTile(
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

class _AddFiles extends StatelessWidget {
  const _AddFiles({required this.link, this.compact = false});
  final LinkStore link;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<bool>(
      key: const Key('files-add'),
      tooltip: text.filesAdd,
      position: PopupMenuPosition.under,
      onSelected: (folders) async {
        try {
          final paths = await LocalFiles.pick(folders: folders);
          if (context.mounted && paths.isNotEmpty) link.stage(paths);
          return;
        } on PlatformException {
          // Do not log the path or the platform's error text.
        } on MissingPluginException {
          // Dropping on the window is still available.
        }
        if (context.mounted) {
          showToast(context, text.filesPickError, kind: ToastKind.error);
        }
      },
      itemBuilder: (context) => [
        for (final (folders, icon, label) in [
          (false, AppIcons.drop, text.filesPick),
          (true, AppIcons.addFolder, text.foldersPick),
        ])
          PopupMenuItem(
            key: Key(folders ? 'pick-folders' : 'pick-files'),
            value: folders,
            child: Row(
              children: [
                Icon(icon, size: AppIconSize.button),
                const SizedBox(width: 10),
                Flexible(child: Text(label)),
              ],
            ),
          ),
      ],
      borderRadius: BorderRadius.circular(kControlRadius),
      child: Ink(
        decoration: BoxDecoration(
          color: softWash(scheme),
          borderRadius: BorderRadius.circular(kControlRadius),
        ),
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(AppIcons.add, size: AppIconSize.inline),
            if (!compact) ...[
              const SizedBox(width: 6),
              Text(
                text.filesAdd,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LayoutButtons extends StatelessWidget {
  const _LayoutButtons({required this.grid, required this.onChanged});
  final bool grid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: softWash(scheme, strength: 0.7),
        borderRadius: BorderRadius.circular(kControlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (isGrid, label, icon) in [
              (true, context.l10n.filesGrid, AppIcons.grid),
              (false, context.l10n.filesList, AppIcons.list),
            ])
              Semantics(
                selected: isGrid == grid,
                child: Tooltip(
                  message: label,
                  child: Material(
                    color: isGrid == grid
                        ? floatingSurface(scheme)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    child: InkWell(
                      key: Key(isGrid ? 'files-grid' : 'files-list'),
                      mouseCursor: clickable,
                      borderRadius: BorderRadius.circular(7),
                      onTap: () => onChanged(isGrid),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Icon(
                          icon,
                          size: AppIconSize.inline,
                          color: isGrid == grid
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Name and size stay outside the image so even a white photo is readable.
/// The full path is available in list view and on hover in either layout.
class _FileTile extends StatefulWidget {
  _FileTile({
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
  State<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<_FileTile> {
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
        final art = _PreviewArt(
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
                      builder: (context, snapshot) => _PreviewArt(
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

class _PreviewArt extends StatelessWidget {
  const _PreviewArt({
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

class _RecipientBar extends StatelessWidget {
  const _RecipientBar({required this.link});
  final LinkStore link;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final paired = link.status!.paired;
    final selected = paired.where((p) => p.id == link.recipient).firstOrNull;
    final busy = link.preparingFor != null;
    final available = selected != null && selected.online && link.error == null;
    final subtitle = switch (selected) {
      null when paired.isEmpty => text.filesNoDevices,
      null when !paired.any((p) => p.online) => text.filesNoConnection,
      null => text.filesOnline(paired.where((p) => p.online).length),
      _ when !available => text.peerOffline,
      PeerEntry(connection: final connection?) => text.peerConnectedVia(
        [pathLabel(text, connection.kind), ?connection.interface].join(' · '),
      ),
      _ => text.deviceConnected,
    };
    final canSwitch =
        !busy && (paired.length > 1 || (selected == null && paired.isNotEmpty));
    final picker = PopupMenuButton<String>(
      key: const Key('files-recipient'),
      enabled: canSwitch,
      tooltip: text.filesChoose,
      borderRadius: BorderRadius.circular(kRowRadius),
      onSelected: (id) => link.reviewFiles(peerId: id),
      itemBuilder: (context) => [
        for (final peer in paired)
          PopupMenuItem(
            key: Key('recipient-${peer.id}'),
            value: peer.id,
            enabled: peer.online,
            child: Row(
              children: [
                Icon(_osIcon(peer.os), size: AppIconSize.button),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    peer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                if (!peer.online)
                  Flexible(
                    child: Text(
                      text.peerOffline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else if (peer.id == selected?.id)
                  const Icon(AppIcons.check, size: AppIconSize.inline),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: available ? scheme.tertiaryContainer : softWash(scheme),
                borderRadius: BorderRadius.circular(kControlRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(
                  selected == null ? AppIcons.devices : _osIcon(selected.os),
                  color: available
                      ? signalColor(scheme)
                      : scheme.onSurfaceVariant,
                  size: AppIconSize.tile,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    selected?.name ??
                        (paired.isEmpty
                            ? text.filesRecipient
                            : text.filesChoose),
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  if (selected != null)
                    StatusChip(
                      color: available ? successColor(scheme) : scheme.outline,
                      label: subtitle,
                      filled: false,
                    )
                  else
                    _Quiet(subtitle, maxLines: 1),
                ],
              ),
            ),
            if (canSwitch)
              const Icon(AppIcons.chevronDown, size: AppIconSize.inline),
          ],
        ),
      ),
    );
    final button = paired.isEmpty
        ? OutlinedButton(
            key: const Key('files-pair'),
            onPressed: link.showDevices,
            child: Text(text.filesPairDevice),
          )
        : FilledButton.icon(
            key: Key('peer-send-${selected?.id ?? "choose"}'),
            onPressed: available && !busy
                ? () => link.sendStaged(selected.id)
                : null,
            icon: const Icon(AppIcons.send, size: AppIconSize.inline),
            label: Text(
              busy ? text.peerPreparing : text.peerSend(link.stagedCount),
            ),
          );
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20;
    return RaisedSurface(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [picker, button],
              )
            : Row(
                children: [
                  Expanded(child: picker),
                  const SizedBox(width: 12),
                  button,
                  const SizedBox(width: 10),
                ],
              ),
      ),
    );
  }
}
