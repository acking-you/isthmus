import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:material_ui/material_ui.dart';

/// The grid or list switch above the staged files.
class LayoutButtons extends StatelessWidget {
  const LayoutButtons({super.key, required this.grid, required this.onChanged});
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
