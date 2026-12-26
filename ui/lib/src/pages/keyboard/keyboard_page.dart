import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/keyboard/add_app_dialog.dart';
import 'package:isthmus_ui/src/pages/keyboard/front_app_line.dart';
import 'package:isthmus_ui/src/pages/keyboard/keyboard_card.dart';
import 'package:isthmus_ui/src/pages/keyboard/keyboard_style_card.dart';
import 'package:isthmus_ui/src/pages/keyboard/rule_card.dart';
import 'package:isthmus_ui/src/pages/keyboard/shortcut_card_view.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/state/shortcut_catalog.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Which keys act as they do on Windows: the style for every keyboard, each
/// keyboard's own facts (layout, F-keys), the shortcut groups, and the apps
/// that need Ctrl left alone.
class KeyboardPage extends StatelessWidget {
  const KeyboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final store = AppScope.of(context).store;
    return PageFrame(
      title: l10n.navKeyboard,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final keyboards = store.devicesOf(DeviceKind.keyboard);
          final rules = store.settings.appRules;
          return PageList(
            listKey: const Key('keyboard-list'),
            children: [
              KeyboardStyleCard(store: store),
              SectionHeader(
                title: l10n.keyboardsSection,
                count: keyboards.length,
              ),
              if (keyboards.isEmpty)
                EmptyNote(icon: AppIcons.keyboard, text: l10n.keyboardNone)
              else
                for (final keyboard in keyboards)
                  KeyboardCard(store: store, device: keyboard),
              SectionHeader(title: l10n.shortcutsSection),
              _Hint(l10n.shortcutsHint),
              for (final card in shortcutCatalog)
                ShortcutCardView(store: store, card: card),
              SectionHeader(
                title: l10n.appRulesSection,
                count: rules.length,
                action: TextButton.icon(
                  key: const Key('keyboard-add-app'),
                  onPressed: () => addAppRule(context, store),
                  icon: const Icon(AppIcons.add, size: AppIconSize.inline),
                  label: Text(l10n.appRulesAdd),
                ),
              ),
              _Hint(l10n.appRulesHint),
              FrontAppLine(app: store.status.frontApp),
              if (rules.isEmpty)
                EmptyNote(icon: AppIcons.windows, text: l10n.appRulesNone)
              else
                for (final rule in rules) RuleCard(store: store, rule: rule),
            ],
          );
        },
      ),
    );
  }
}

/// A quiet sentence under a section header.
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: quietText(theme.colorScheme),
          fontSize: 12.5,
        ),
      ),
    );
  }
}
