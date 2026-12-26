import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the picked language is for this text or for every one.
class PopupKeepButton extends StatelessWidget {
  const PopupKeepButton({super.key, required this.popup});

  final PopupController popup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final kept = popup.kept;
    return Tooltip(
      message: l10n.translateKeepHint,
      child: Semantics(
        toggled: kept,
        child: Material(
          color: kept ? scheme.primary : Colors.transparent,
          shape: StadiumBorder(
            side: BorderSide(color: kept ? scheme.primary : scheme.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('popup-keep'),
            mouseCursor: clickable,
            onTap: popup.toggleKept,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                kept ? l10n.translateAlways : l10n.translateOnce,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: kept ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
