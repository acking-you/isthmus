import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/style_segments.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Windows or Mac for every keyboard at once; Custom shows, unchosen, when
/// the keyboards or groups are mixed.
class KeyboardStyleCard extends StatelessWidget {
  const KeyboardStyleCard({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final style = store.settings.keyboardStyle;
    return GroupCard(
      title: l10n.keyboardStyleTitle,
      icon: AppIcons.keyboard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StyleSegments(
            key: const Key('keyboard-style'),
            keyPrefix: 'keyboard-style',
            selected: style,
            withCustom: false,
            onChanged: (preset) =>
                store.applyPreset(preset, PresetTarget.keyboard),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.keyboardStyleHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: quietText(theme.colorScheme),
            ),
          ),
        ],
      ),
    );
  }
}
