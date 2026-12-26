import 'package:material_ui/material_ui.dart';

/// The border of the app's filled fields. At rest it draws nothing (the fill
/// is the field); focused or in error it draws a ring, with an optional soft
/// [glow] so focus reads as the field lighting up. Not an outline border, so
/// a floating label sits inside the fill instead of straddling its edge.
class FieldBorder extends InputBorder {
  const FieldBorder({
    super.borderSide = BorderSide.none,
    this.borderRadius = const BorderRadius.all(Radius.circular(4)),
    this.glow,
  });

  final BorderRadius borderRadius;
  final Color? glow;

  @override
  bool get isOutline => false;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(borderSide.width);

  @override
  FieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    Color? glow,
  }) => FieldBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
    glow: glow ?? this.glow,
  );

  @override
  FieldBorder scale(double t) => FieldBorder(
    borderSide: borderSide.scale(t),
    borderRadius: borderRadius * t,
    glow: glow,
  );

  RRect _shape(Rect rect) => borderRadius.toRRect(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_shape(rect).deflate(borderSide.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_shape(rect));

  @override
  bool get preferPaintInterior => true;

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) => canvas.drawRRect(_shape(rect), paint);

  static FieldBorder _lerp(FieldBorder a, FieldBorder b, double t) =>
      FieldBorder(
        borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
        borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
        glow: Color.lerp(a.glow, b.glow, t),
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is FieldBorder ? _lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is FieldBorder ? _lerp(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    final shape = _shape(rect);
    if (glow case final glow? when glow.a > 0) {
      canvas.drawRRect(
        shape.inflate(2.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = glow,
      );
    }
    if (borderSide.style == BorderStyle.none || borderSide.width == 0) return;
    canvas.drawRRect(shape.deflate(borderSide.width / 2), borderSide.toPaint());
  }

  @override
  bool operator ==(Object other) =>
      other is FieldBorder &&
      other.borderSide == borderSide &&
      other.borderRadius == borderRadius &&
      other.glow == glow;

  @override
  int get hashCode => Object.hash(borderSide, borderRadius, glow);
}
