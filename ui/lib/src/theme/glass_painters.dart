import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

RRect _rrect(BorderRadius radius, Rect rect) =>
    radius.toRRect(rect).scaleRadii();

/// The glass's body: its fill, and a sheen washed down from the top edge.
class GlassBodyPainter extends CustomPainter {
  const GlassBodyPainter({
    required this.borderRadius,
    required this.fill,
    required this.sheen,
  });

  final BorderRadius borderRadius;
  final Color fill;
  final Color sheen;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = _rrect(borderRadius, rect);
    canvas.drawRRect(rrect, Paint()..color = fill);
    // The sheen fades out by the middle, so tall panels keep a clear body and
    // short capsules read as lit from above.
    final reach = size.height < 72 ? 1.0 : 72 / size.height;
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [sheen, sheen.withValues(alpha: 0)],
          stops: [0, 0.55 * reach.clamp(0.0, 1.0)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(GlassBodyPainter old) =>
      old.borderRadius != borderRadius ||
      old.fill != fill ||
      old.sheen != sheen;
}

/// The glass's edge: a hairline outside, and a rim lit from the top-left.
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter({
    required this.borderRadius,
    required this.light,
    required this.shade,
    required this.hairline,
  });

  final BorderRadius borderRadius;
  final Color light;
  final Color shade;
  final Color hairline;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;
    canvas.drawRRect(
      _rrect(borderRadius, rect.deflate(0.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = hairline,
    );
    canvas.drawRRect(
      _rrect(borderRadius, rect.deflate(1.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            light,
            shade,
            shade,
            light.withValues(alpha: light.a * 0.5),
          ],
          stops: const [0, 0.38, 0.7, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(GlassRimPainter old) =>
      old.borderRadius != borderRadius ||
      old.light != light ||
      old.shade != shade ||
      old.hairline != hairline;
}

/// Paints [shadows] for a rounded box only outside it, so a translucent
/// surface over it is not greyed by its own shadow.
class OuterShadowPainter extends CustomPainter {
  const OuterShadowPainter({required this.borderRadius, required this.shadows});

  final BorderRadius borderRadius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty || shadows.isEmpty) return;
    final rrect = _rrect(borderRadius, rect);
    var reach = 0.0;
    for (final s in shadows) {
      final r = s.blurRadius * 2 + s.spreadRadius + s.offset.distance;
      if (r > reach) reach = r;
    }
    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(rect.inflate(reach + 4)),
        Path()..addRRect(rrect),
      ),
    );
    for (final s in shadows) {
      canvas.drawRRect(
        rrect.shift(s.offset).inflate(s.spreadRadius),
        Paint()
          ..color = s.color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s.blurSigma),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(OuterShadowPainter old) =>
      old.borderRadius != borderRadius || !listEquals(old.shadows, shadows);
}
