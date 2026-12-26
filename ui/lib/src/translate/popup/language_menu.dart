import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/language_names.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:material_ui/material_ui.dart';

/// The automatic rule, and the languages to pick instead of it.
class PopupLanguageMenu extends StatelessWidget {
  const PopupLanguageMenu({
    super.key,
    required this.popup,
    required this.onPicked,
  });

  final PopupController popup;
  final ValueChanged<Language?> onPicked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chosen = popup.chosen;
    final direction = popup.phase == PopupPhase.input
        ? null
        : popup.translation?.direction;
    // The language the text is already in is no use, unless it is mixed.
    final offered = [
      for (final language in Language.targets)
        if (direction == null ||
            direction.mixed ||
            language != direction.source ||
            language == chosen)
          language,
    ];
    Widget item(Language? language, Widget child) => InkWell(
      key: Key('popup-into-${language?.name ?? 'auto'}'),
      mouseCursor: clickable,
      borderRadius: BorderRadius.circular(kControlRadius),
      onTap: () => onPicked(language),
      child: Ink(
        decoration: BoxDecoration(
          color: language == chosen ? softWash(scheme) : null,
          borderRadius: BorderRadius.circular(kControlRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: child,
        ),
      ),
    );
    final style = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      color: scheme.onSurface,
    );
    final quiet = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      color: quietText(scheme),
    );
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(236).clamp(236, 420),
      child: Material(
        color: floatingSurface(scheme),
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kMenuRadius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              item(
                null,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.translateAutoItem,
                      style: style?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(l10n.translateAutoItemHint, style: quiet),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Divider(height: 1),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
                child: Text(l10n.translateThisTime, style: quiet),
              ),
              for (var i = 0; i < offered.length; i += 2)
                Row(
                  children: [
                    for (final language in [
                      offered[i],
                      offered.elementAtOrNull(i + 1),
                    ])
                      Expanded(
                        child: language == null
                            ? const SizedBox.shrink()
                            : item(
                                language,
                                Text(
                                  languageName(l10n, language),
                                  style: style,
                                ),
                              ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
