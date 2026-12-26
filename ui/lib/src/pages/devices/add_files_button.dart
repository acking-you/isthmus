import 'package:flutter/services.dart'
    show PlatformException, MissingPluginException;
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/desktop/local_files.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/app_toast.dart';
import 'package:material_ui/material_ui.dart';

/// The menu that picks files or folders and adds them to the draft.
class AddFilesButton extends StatelessWidget {
  const AddFilesButton({super.key, required this.link, this.compact = false});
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
