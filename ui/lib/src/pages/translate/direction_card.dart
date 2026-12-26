import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/language_picker.dart';
import 'package:isthmus_ui/src/pages/translate/translate_row.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The languages a translation goes into, and what the shortcut does when
/// nothing is selected.
class DirectionCard extends StatelessWidget {
  const DirectionCard({super.key, required this.store, required this.settings});

  final TranslateStore store;
  final TranslateSettings settings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GroupCard(
      title: l10n.translateHow,
      icon: AppIcons.kvm,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TranslateRow(
            title: l10n.translateInto,
            hint: l10n.translateIntoHint,
            child: LanguagePicker(
              name: 'target',
              selected: settings.target,
              automatic: l10n.translateIntoAuto,
              onPicked: (language) =>
                  store.update((s) => s.withTarget(language)),
            ),
          ),
          if (settings.target == null)
            TranslateRow(
              title: l10n.translateOther,
              hint: l10n.translateOtherHint,
              child: LanguagePicker(
                name: 'other',
                selected: settings.otherTarget,
                onPicked: (language) => store.update(
                  (s) => s.withOtherTarget(language ?? Language.zh),
                ),
              ),
            ),
          TranslateRow(
            title: l10n.translateNoSelection,
            hint: settings.useClipboard
                ? l10n.translateNoSelectionClipHint
                : l10n.translateNoSelectionAskHint,
            // Large text can make both choices wider than the row.
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: GlassSegmented<bool>(
                expand: false,
                selected: settings.useClipboard,
                onChanged: (on) => store.update((s) => s.withUseClipboard(on)),
                segments: [
                  GlassSegment(
                    key: const Key('translate-empty-ask'),
                    value: false,
                    label: l10n.translateNoSelectionAsk,
                  ),
                  GlassSegment(
                    key: const Key('translate-empty-clipboard'),
                    value: true,
                    label: l10n.translateNoSelectionClip,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
