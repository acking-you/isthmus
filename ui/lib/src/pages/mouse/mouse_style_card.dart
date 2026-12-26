import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/style_segments.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Windows | Mac | Custom for every mouse at once.
class MouseStyleCard extends StatelessWidget {
  const MouseStyleCard({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GroupCard(
      title: l10n.mouseStyleTitle,
      icon: AppIcons.wheel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StyleSegments(
            key: const Key('mouse-style'),
            keyPrefix: 'mouse-style',
            selected: store.settings.mouseStyle,
            withCustom: true,
            onChanged: (preset) =>
                store.applyPreset(preset, PresetTarget.mouse),
          ),
          const SizedBox(height: 10),
          QuietText(l10n.mouseStyleHint),
          const SizedBox(height: 8),
          SwitchRow(
            switchKey: const Key('mouse-middle-drag'),
            title: l10n.middleDragTitle,
            subtitle: l10n.middleDragHint,
            value: store.settings.middleDragScroll,
            onChanged: (on) => store.update((s) => s.withMiddleDragScroll(on)),
          ),
        ],
      ),
    );
  }
}
