import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/widgets/brand_mark.dart';

/// Render both states once per language. AppKit and OLE retain the 2x
/// images and switch between them without waking a hidden Flutter surface.
Future<Map<String, Uint8List>> dropArtwork(AppLocalizations text) async {
  Future<Uint8List> render(Size size, void Function(Canvas) draw) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(2);
    draw(canvas);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        size.width.toInt() * 2,
        size.height.toInt() * 2,
      );
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw const FormatException('Could not render the corner');
        }
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  final art = _CornerArt(text);
  return {
    'hint': await render(const Size(320, 80), art.hint),
    'panel': await render(const Size(352, 336), art.panel),
  };
}

class _CornerArt {
  const _CornerArt(this.text);
  final AppLocalizations text;

  void hint(Canvas canvas) {
    _surface(canvas, const Rect.fromLTWH(16, 14, 288, 48), 19);
    _mark(canvas, const Offset(32, 27));
    _label(canvas, text.dropCornerCaption, const Offset(65, 38), 14, 226);
  }

  void panel(Canvas canvas) {
    _surface(canvas, const Rect.fromLTWH(16, 14, 320, 300), 22);
    _mark(canvas, const Offset(35, 30));
    _label(canvas, 'Isthmus', const Offset(66, 41), 15, 235);
    final field = RRect.fromRectAndRadius(
      const Rect.fromLTWH(32, 68, 288, 230),
      const Radius.circular(15),
    );
    canvas.drawRRect(
      field,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.31),
          radius: 0.79,
          colors: [Color(0xFF254F82), Color(0xFF192D45)],
        ).createShader(field.outerRect),
    );
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.4
      ..color = const Color(0xFF5BACFF);
    final outline = (Path()..addRRect(field)).computeMetrics().first;
    final step = outline.length / (outline.length / 10).round();
    for (var d = 0.0; d < outline.length; d += step) {
      canvas.drawPath(outline.extractPath(d, d + step * 0.52), dash);
    }
    canvas.save();
    canvas.translate(176, 149);
    _folder(canvas);
    canvas.restore();
    _label(
      canvas,
      text.dropCornerTitle,
      const Offset(176, 228),
      21,
      268,
      centered: true,
    );
    _label(
      canvas,
      text.dropCornerDetail,
      const Offset(176, 261),
      13,
      268,
      centered: true,
      detail: true,
    );
  }

  void _mark(Canvas canvas, Offset start) {
    canvas.save();
    canvas.translate(start.dx, start.dy);
    const BrandIconPainter().paint(canvas, const Size.square(22));
    canvas.restore();
  }

  void _label(
    Canvas canvas,
    String s,
    Offset origin,
    double size,
    double maxWidth, {
    bool centered = false,
    bool detail = false,
  }) {
    final line = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: uiFontFamily,
          fontFamilyFallback: uiCjkFallback,
          color: detail ? const Color(0xFFC1D6EC) : const Color(0xFFFAFBFF),
          fontWeight: detail ? FontWeight.w500 : FontWeight.w600,
          fontSize: size,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    if (line.width > maxWidth) canvas.scale(maxWidth / line.width);
    line.paint(
      canvas,
      Offset(centered ? -line.width / 2 : 0, -line.height / 2),
    );
    canvas.restore();
    line.dispose();
  }

  void _surface(Canvas canvas, Rect rect, double radius) {
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.drawRRect(
      shape.shift(const Offset(0, 4)),
      Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7)
        ..color = const Color(0x64000000),
    );
    canvas.drawRRect(shape, Paint()..color = const Color(0xFC24262B));
    canvas.drawRRect(
      shape,
      Paint()
        ..color = const Color(0x30FFFFFF)
        ..style = PaintingStyle.stroke,
    );
  }

  /// Two sheets, an open folder and a folded paper plane.
  void _folder(Canvas canvas) {
    final back = Path()
      ..moveTo(-51, 26)
      ..lineTo(-51, -29)
      ..quadraticBezierTo(-51, -39, -41, -39)
      ..lineTo(-15, -39)
      ..cubicTo(-8, -39, -5, -29, 2, -29)
      ..lineTo(41, -29)
      ..quadraticBezierTo(51, -29, 51, -19)
      ..lineTo(51, 26)
      ..close();
    canvas.drawPath(back, Paint()..color = const Color(0xFF3782DD));
    for (final (angle, color) in [
      (-0.15, const Color(0xFFADD7FF)),
      (0.12, const Color(0xFFF0F8FF)),
    ]) {
      canvas.save();
      canvas.rotate(angle);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-39, -44, 78, 70),
          const Radius.circular(7),
        ),
        Paint()..color = color,
      );
      for (final y in [-34.0, -26.0]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(-29, y, y == -34 ? 28 : 51, 4),
            const Radius.circular(2),
          ),
          Paint()..color = const Color(0xFFD1E4F7),
        );
      }
      canvas.restore();
    }
    final front = Path()
      ..moveTo(-45, -13)
      ..lineTo(45, -13)
      ..quadraticBezierTo(57, -13, 55, -1)
      ..lineTo(49, 36)
      ..quadraticBezierTo(48, 44, 39, 44)
      ..lineTo(-39, 44)
      ..quadraticBezierTo(-48, 44, -49, 36)
      ..lineTo(-55, -1)
      ..quadraticBezierTo(-57, -13, -45, -13)
      ..close();
    canvas.drawShadow(front, const Color(0x8007275F), 7, false);
    canvas.drawPath(
      front,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF88D3FF), Color(0xFF297FFA)],
        ).createShader(front.getBounds()),
    );
    canvas.drawPath(
      front,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x65D9F3FF),
    );
    final plane = Path()
      ..moveTo(-18, 13)
      ..lineTo(18, -2)
      ..lineTo(8, 32)
      ..lineTo(-2, 18)
      ..lineTo(10, 6)
      ..lineTo(-6, 16)
      ..close();
    canvas.drawPath(plane, Paint()..color = const Color(0xFFFAFDFF));
  }
}
