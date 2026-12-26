import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The one switch, and the one click that makes everything Windows.
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = store.settings;
    final keyboard = settings.keyboardStyle;
    final mouse = settings.mouseStyle;
    final allWindows =
        keyboard == ProfileStyle.windows && mouse == ProfileStyle.windows;
    final go = AppScope.of(context).go;
    return RaisedSurface(
      radius: kCardRadius,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 18, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.heroTitle,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                Transform.scale(
                  scale: 1.15,
                  child: Switch(
                    key: const Key('overview-enabled'),
                    value: settings.enabled,
                    onChanged: store.anotherInstance
                        ? null
                        : (on) => store.setEnabled(on),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              settings.enabled ? l10n.heroOn : l10n.heroOff,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StyleChip(
                  key: const Key('overview-keyboard-style'),
                  icon: AppIcons.keyboard,
                  label: l10n.heroKeyboardStyle(styleLabel(l10n, keyboard)),
                  onTap: () => go(AppPage.keyboard),
                ),
                _StyleChip(
                  key: const Key('overview-mouse-style'),
                  icon: AppIcons.mouse,
                  label: l10n.heroMouseStyle(styleLabel(l10n, mouse)),
                  onTap: () => go(AppPage.mouse),
                ),
              ],
            ),
            if (!allWindows) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('overview-apply-windows'),
                onPressed: store.anotherInstance
                    ? null
                    : () => store.applyPreset(Preset.windows, PresetTarget.all),
                icon: const Icon(
                  AppIcons.applyWindows,
                  size: AppIconSize.button,
                ),
                label: Text(l10n.heroApplyWindows),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A style as a quiet pill that opens its page.
class _StyleChip extends StatelessWidget {
  const _StyleChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: softWash(scheme),
      shape: const StadiumBorder(),
      child: InkWell(
        mouseCursor: clickable,
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: AppIconSize.inline,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
