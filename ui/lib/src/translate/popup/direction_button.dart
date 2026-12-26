import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/language_names.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:material_ui/material_ui.dart';

/// The pill in the header that names the direction, from the language
/// found to the one translated into, and opens the language menu.
class PopupDirectionButton extends StatelessWidget {
  const PopupDirectionButton({
    super.key,
    required this.popup,
    required this.expanded,
    required this.onTap,
  });

  final PopupController popup;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall!.copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      color: scheme.onSurface,
    );
    final chosen = popup.chosen;
    final direction = popup.phase == PopupPhase.input
        ? null
        : popup.translation?.direction;
    final from = direction == null
        ? null
        : direction.mixed
        ? l10n.translateMainly(languageName(l10n, direction.source))
        : languageName(l10n, direction.source);
    final to = languageName(
      l10n,
      direction?.target ?? chosen ?? Language.unknown,
    );
    return Semantics(
      expanded: expanded,
      child: Material(
        color: softWash(scheme),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('popup-direction'),
          mouseCursor: clickable,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chosen == null) ...[
                  Text(
                    l10n.translateAuto,
                    style: style.copyWith(color: quietText(scheme)),
                  ),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    from ?? (chosen == null ? l10n.translateBoth : to),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: from == null ? null : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (from != null) ...[
                  const SizedBox(width: 6),
                  Icon(AppIcons.into, size: 13, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      to,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                ],
                const SizedBox(width: 5),
                Icon(
                  AppIcons.chevronDown,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
