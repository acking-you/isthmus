import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/translate/language_names.dart';
import 'package:material_ui/material_ui.dart';

/// A language on a button that opens the list. A null pick is the
/// automatic rule, offered when [automatic] names it.
class LanguagePicker extends StatelessWidget {
  const LanguagePicker({
    super.key,
    required this.name,
    required this.selected,
    required this.onPicked,
    this.automatic,
  });

  final String name;
  final Language? selected;
  final String? automatic;
  final ValueChanged<Language?> onPicked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final automatic = this.automatic;
    return MenuAnchor(
      builder: (context, menu, _) => OutlinedButton(
        key: Key('translate-$name'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                selected == null
                    ? automatic ?? ''
                    : languageName(l10n, selected!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            const Icon(AppIcons.chevronDown, size: AppIconSize.inline),
          ],
        ),
      ),
      menuChildren: [
        if (automatic != null)
          MenuItemButton(
            key: Key('translate-$name-auto'),
            onPressed: () => onPicked(null),
            child: Text(automatic),
          ),
        for (final language in Language.targets)
          MenuItemButton(
            key: Key('translate-$name-${language.name}'),
            onPressed: () => onPicked(language),
            child: Text(languageName(l10n, language)),
          ),
      ],
    );
  }
}
