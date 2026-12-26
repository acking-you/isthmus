import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:material_ui/material_ui.dart';

/// Windows | Mac (| Custom) as a segmented control that applies a preset.
/// Custom is never chosen by a click: it is what mixed values are called,
/// shown selected (and only shown, unless [withCustom]) when they are.
class StyleSegments extends StatelessWidget {
  const StyleSegments({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.onChanged,
    required this.withCustom,
  });

  final String keyPrefix;
  final ProfileStyle selected;
  final ValueChanged<Preset> onChanged;

  /// Show Custom even when the values match a preset.
  final bool withCustom;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GlassSegmented<ProfileStyle>(
      expand: false,
      selected: selected,
      onChanged: (style) {
        switch (style) {
          case ProfileStyle.windows:
            onChanged(Preset.windows);
          case ProfileStyle.mac:
            onChanged(Preset.mac);
          case ProfileStyle.custom:
            // Disabled: mixed values are named, never chosen.
            break;
        }
      },
      segments: [
        GlassSegment(
          key: Key('$keyPrefix-windows'),
          value: ProfileStyle.windows,
          label: styleLabel(l10n, ProfileStyle.windows),
        ),
        GlassSegment(
          key: Key('$keyPrefix-mac'),
          value: ProfileStyle.mac,
          label: styleLabel(l10n, ProfileStyle.mac),
        ),
        if (withCustom || selected == ProfileStyle.custom)
          GlassSegment(
            key: Key('$keyPrefix-custom'),
            value: ProfileStyle.custom,
            label: styleLabel(l10n, ProfileStyle.custom),
            enabled: false,
          ),
      ],
    );
  }
}
