import 'package:isthmus_ui/src/theme/glass.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/theme/motion.dart';
import 'package:material_ui/material_ui.dart';

/// One choice of a [GlassSegmented].
@immutable
class GlassSegment<T> {
  const GlassSegment({
    required this.value,
    required this.label,
    this.icon,
    this.key,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;

  /// The key of its tappable area.
  final Key? key;

  /// Whether it can be chosen. A disabled segment stays in place, faded, so
  /// the choice it would offer is still visible.
  final bool enabled;
}

/// A segmented control in the app's material: a recessed track with a pane of
/// glass that glides, with a little spring, to the chosen segment. [expand]
/// shares the full width; otherwise every segment takes the widest label's.
class GlassSegmented<T> extends StatelessWidget {
  const GlassSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = true,
    this.height = 34,
  });

  final List<GlassSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool expand;
  final double height;

  static const double _inset = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final light = scheme.brightness == Brightness.light;
    const labelStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    final index = segments.indexWhere((s) => s.value == selected);
    final scaled = MediaQuery.textScalerOf(context).scale(height);
    double natural(GlassSegment<T> s) =>
        measureTextLine(context, s.label, labelStyle).width.ceilToDouble() +
        (s.icon == null ? 0 : 22) +
        28;
    return LayoutBuilder(
      builder: (context, box) {
        final width = expand && box.maxWidth.isFinite
            ? (box.maxWidth - 2 * _inset) / segments.length
            : segments.map(natural).fold(0.0, (a, b) => a > b ? a : b);
        final radius = BorderRadius.circular(scaled / 2);
        return Container(
          height: scaled,
          width: width * segments.length + 2 * _inset,
          padding: const EdgeInsets.all(_inset),
          decoration: BoxDecoration(
            color: light
                ? Colors.black.withValues(alpha: 0.055)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: radius,
          ),
          child: Stack(
            children: [
              if (index >= 0)
                AnimatedPositioned(
                  duration: Motion.of(
                    context,
                    const Duration(milliseconds: 480),
                  ),
                  curve: Motion.spring,
                  left: index * width,
                  top: 0,
                  bottom: 0,
                  width: width,
                  child: IgnorePointer(
                    child: Glass(
                      depth: GlassDepth.chrome,
                      borderRadius: radius,
                      tint: light
                          ? Colors.white.withValues(alpha: 0.95)
                          : Colors.white.withValues(alpha: 0.13),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              Row(
                children: [
                  for (final segment in segments)
                    SizedBox(
                      width: width,
                      child: _segment(context, segment, labelStyle, radius),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _segment(
    BuildContext context,
    GlassSegment<T> segment,
    TextStyle style,
    BorderRadius radius,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final chosen = segment.value == selected;
    final ink = !segment.enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : chosen
        ? scheme.onSurface
        : scheme.onSurfaceVariant;
    return Semantics(
      selected: chosen,
      enabled: segment.enabled,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: segment.key,
          mouseCursor: clickable,
          borderRadius: radius,
          onTap: chosen || !segment.enabled
              ? null
              : () => onChanged(segment.value),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (segment.icon != null) ...[
                  Icon(segment.icon, size: 16, color: ink),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: ink,
                      fontWeight: chosen ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
