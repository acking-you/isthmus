import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/pages/devices/add_files_button.dart';
import 'package:isthmus_ui/src/pages/devices/link_labels.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The device overview keeps a way back to the draft while pairing.
class FilesEntry extends StatelessWidget {
  const FilesEntry({super.key, required this.link});

  final LinkStore link;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final waiting = link.stagedCount > 0;
    return GroupCard(
      key: const Key('devices-staged'),
      title: text.devicesDropTitle,
      icon: AppIcons.files,
      trailing: waiting
          ? TextButton.icon(
              key: const Key('files-review'),
              onPressed: link.reviewFiles,
              icon: const Icon(AppIcons.chevronRight, size: AppIconSize.inline),
              iconAlignment: IconAlignment.end,
              label: Text(text.filesReview),
            )
          : AddFilesButton(link: link),
      child: QuietText(
        waiting
            ? '${text.filesCount(link.stagedCount)} · ${baseName(link.staged.first)}'
            : AppScope.of(context).prefs.dropCorner
            ? text.devicesCornerDropHint
            : text.devicesDropHint,
        maxLines: 2,
      ),
    );
  }
}
