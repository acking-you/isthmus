import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The window's ground: [backdropBase] with [backdropGlows] washed over it.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _BackdropPainter(
              base: backdropBase(scheme),
              glows: backdropGlows(scheme),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// The window's ground and the soft light on it.
class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({required this.base, required this.glows});

  final Color base;
  final List<({Alignment center, double radius, Color color})> glows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = base);
    for (final glow in glows) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: glow.center,
            radius: glow.radius,
            colors: [glow.color, glow.color.withValues(alpha: 0)],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.base != base || old.glows != glows;
}
