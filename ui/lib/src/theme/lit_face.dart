import 'package:material_ui/material_ui.dart';

/// The lit face the button themes lay over a button's fill: a sheen down from
/// the top and a highlight along the upper rim, so a capsule reads as a raised
/// piece of glass rather than a flat shape. Disabled buttons stay flat.
class LitFace extends StatelessWidget {
  const LitFace({
    super.key,
    required this.states,
    required this.child,
    this.glass = false,
  });

  final Set<WidgetState> states;
  final Widget? child;

  /// The translucent secondary style rather than a filled one.
  final bool glass;

  @override
  Widget build(BuildContext context) {
    if (states.contains(WidgetState.disabled)) {
      return child ?? const SizedBox.shrink();
    }
    final light = Theme.of(context).brightness == Brightness.light;
    final pressed = states.contains(WidgetState.pressed);
    final double sheen;
    final double rim;
    if (glass) {
      sheen = light ? 0.55 : 0.06;
      rim = light ? 0.95 : 0.16;
    } else {
      sheen = light ? 0.16 : 0.42;
      rim = light ? 0.22 : 0.6;
    }
    return CustomPaint(
      painter: _LitFacePainter(sheen: pressed ? sheen * 0.4 : sheen, rim: rim),
      child: child,
    );
  }
}

/// A button's sheen and upper rim, clipped to its capsule.
class _LitFacePainter extends CustomPainter {
  const _LitFacePainter({required this.sheen, required this.rim});

  final double sheen;
  final double rim;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;
    // Buttons do not clip, so the sheen is clipped to the capsule here or its
    // square corners show past the curve on a dark page.
    final radius = Radius.circular(size.shortestSide / 2);
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(rect, radius))
      ..drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: sheen),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.6],
          ).createShader(rect),
      )
      ..restore();
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.5), radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: rim),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0, 0.5],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_LitFacePainter old) =>
      old.sheen != sheen || old.rim != rim;
}
