import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/state/shortcut_catalog.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/motion.dart';
import 'package:isthmus_ui/src/widgets/keycap.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// One shortcut group: its switch, and its examples behind a disclosure, so
/// at rest the page shows names and values.
class ShortcutCardView extends StatefulWidget {
  const ShortcutCardView({super.key, required this.store, required this.card});

  final AppStore store;
  final ShortcutCard card;

  @override
  State<ShortcutCardView> createState() => _ShortcutCardViewState();
}

class _ShortcutCardViewState extends State<ShortcutCardView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = widget.card;
    final group = card.group;
    final store = widget.store;
    final examples = _open
        ? Padding(
            padding: const EdgeInsets.fromLTRB(30, 0, 4, 10),
            child: Column(
              children: [
                for (final example in card.examples)
                  _ExampleRow(example: example),
              ],
            ),
          )
        : const SizedBox(width: double.infinity);
    return ListCard(
      key: Key('keyboard-card-${card.id}'),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                card.icon,
                size: AppIconSize.button,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title(l10n),
                      style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      card.summary(l10n),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: quietText(scheme),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (group == null)
                Text(
                  l10n.alwaysOn,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                )
              else
                Switch(
                  key: Key('keyboard-group-${card.id}'),
                  value: store.settings.groupEnabled(group),
                  onChanged: (on) =>
                      store.update((s) => s.withGroup(group, on)),
                ),
            ],
          ),
          if (group == ShortcutGroup.inputSource)
            _ShiftSwitchRow(
              store: store,
              groupOn: store.settings.groupEnabled(group!),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.only(left: 18),
              child: TextButton.icon(
                key: Key('keyboard-card-${card.id}-expand'),
                style: TextButton.styleFrom(
                  foregroundColor: scheme.onSurfaceVariant,
                  // A button's text style replaces the inherited one, so it
                  // carries the theme's face rather than a bare size.
                  textStyle: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onPressed: () => setState(() => _open = !_open),
                icon: Icon(
                  _open ? AppIcons.chevronUp : AppIcons.chevronDown,
                  size: AppIconSize.inline,
                ),
                label: Text(_open ? l10n.hideExamples : l10n.showExamples),
              ),
            ),
          ),
          // A zero-length AnimatedSize finishes inside its own layout, which
          // Flutter forbids, so reduced motion swaps it for the plain child.
          if (Motion.reduced(context))
            examples
          else
            AnimatedSize(
              duration: Motion.medium,
              curve: Motion.move,
              alignment: Alignment.topCenter,
              child: examples,
            ),
        ],
      ),
    );
  }
}

/// The input source card's own choice: a lone Shift tap switches between
/// the input method and ABC. Off while the card's group is off, which
/// switches it off too.
class _ShiftSwitchRow extends StatelessWidget {
  const _ShiftSwitchRow({required this.store, required this.groupOn});

  final AppStore store;
  final bool groupOn;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 8, 0, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.shiftSwitchTitle, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  l10n.shiftSwitchHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: quietText(scheme),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            key: const Key('keyboard-shift-switch'),
            value: groupOn && store.settings.shiftSwitchesInput,
            onChanged: groupOn
                ? (on) => store.update((s) => s.withShiftSwitchesInput(on))
                : null,
          ),
        ],
      ),
    );
  }
}

/// A Windows chord, what it becomes on the Mac, and what it does.
class _ExampleRow extends StatelessWidget {
  const _ExampleRow({required this.example});

  final ShortcutExample example;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mac = example.mac;
    final app = example.app;
    final does = app == null
        ? example.does(l10n)
        : '${app(l10n)} · ${example.does(l10n)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(flex: 5, child: KeyChord(example.windows)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Icon(
              AppIcons.chevronRight,
              size: AppIconSize.inline,
              color: onSurfaceMuted(scheme),
            ),
          ),
          Expanded(
            flex: 4,
            child: mac == null
                ? const SizedBox.shrink()
                : KeyChord(mac, mac: true),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: Text(
              does,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
