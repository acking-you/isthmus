import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:material_ui/material_ui.dart';

/// A change to one field of a profile, applied to whatever the profile is
/// when the write is sent, so two quick changes never undo each other.
typedef ProfileEdit = MouseProfile Function(MouseProfile profile);

/// Every setting of a [MouseProfile]. A number is enabled only while the
/// switch it tunes is on, as it counts only then.
class ProfileEditor extends StatelessWidget {
  const ProfileEditor({
    super.key,
    required this.keyPrefix,
    required this.profile,
    required this.onEdit,
  });

  /// Keys are `<keyPrefix>-direction`, `-linear`, `-lines`, `-pointer`,
  /// `-speed`, `-side` and `-zoom`.
  final String keyPrefix;
  final MouseProfile profile;
  final ValueChanged<ProfileEdit> onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = profile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceRow(
          label: l10n.wheelDirection,
          child: GlassSegmented<bool>(
            key: Key('$keyPrefix-direction'),
            expand: false,
            selected: p.reverseWheel,
            onChanged: (reverse) =>
                onEdit((m) => m.copyWith(reverseWheel: reverse)),
            segments: [
              GlassSegment(
                key: Key('$keyPrefix-direction-windows'),
                value: true,
                label: l10n.styleWindows,
              ),
              GlassSegment(
                key: Key('$keyPrefix-direction-mac'),
                value: false,
                label: l10n.styleMacOS,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SwitchRow(
          switchKey: Key('$keyPrefix-linear'),
          title: l10n.linearWheel,
          value: p.linearWheel,
          onChanged: (on) => onEdit((m) => m.copyWith(linearWheel: on)),
        ),
        SliderRow(
          sliderKey: Key('$keyPrefix-lines'),
          label: l10n.linesPerNotch,
          value: p.linesPerNotch,
          min: MouseProfile.minLines,
          max: MouseProfile.maxLines,
          valueLabel: l10n.linesValue,
          onChanged: p.linearWheel
              ? (lines) => onEdit((m) => m.copyWith(linesPerNotch: lines))
              : null,
        ),
        const SizedBox(height: 6),
        ChoiceRow(
          label: l10n.pointerMode,
          child: GlassSegmented<PointerMode>(
            key: Key('$keyPrefix-pointer'),
            expand: false,
            selected: p.pointer,
            onChanged: (mode) => onEdit((m) => m.copyWith(pointer: mode)),
            segments: [
              GlassSegment(
                key: Key('$keyPrefix-pointer-windows'),
                value: PointerMode.windows,
                label: l10n.styleWindows,
              ),
              GlassSegment(
                key: Key('$keyPrefix-pointer-mac'),
                value: PointerMode.system,
                label: l10n.styleMacOS,
              ),
            ],
          ),
        ),
        SliderRow(
          sliderKey: Key('$keyPrefix-speed'),
          label: l10n.pointerSpeed,
          value: p.pointerSpeed,
          min: MouseProfile.minSpeed,
          max: MouseProfile.maxSpeed,
          valueLabel: l10n.pointerSpeedValue,
          marker: (MouseProfile.windowsSpeed, l10n.pointerSpeedWindowsDefault),
          onChanged: p.pointer == PointerMode.windows
              ? (speed) => onEdit((m) => m.copyWith(pointerSpeed: speed))
              : null,
        ),
        SwitchRow(
          switchKey: Key('$keyPrefix-side'),
          title: l10n.sideButtons,
          subtitle: l10n.sideButtonsHint,
          value: p.sideButtons,
          onChanged: (on) => onEdit((m) => m.copyWith(sideButtons: on)),
        ),
        SwitchRow(
          switchKey: Key('$keyPrefix-zoom'),
          title: l10n.ctrlWheelZoom,
          value: p.ctrlWheelZoom,
          onChanged: (on) => onEdit((m) => m.copyWith(ctrlWheelZoom: on)),
        ),
      ],
    );
  }
}
