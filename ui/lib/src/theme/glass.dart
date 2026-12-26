/// The app's layered material, back to front:
///
/// 1. [AppBackdrop] — the window's ground, a neutral lit softly from above;
/// 2. the navigation rail, drawn straight on the backdrop;
/// 3. [ContentSheet] — the opaque, rounded page the content lives on;
/// 4. [Glass] — translucent panels floating above the sheet, blurring what
///    moves beneath them, lit along a rim.
///
/// Every surface states its layer rather than picking a grey, which is what
/// gives the app depth without outlines.
library;

import 'dart:ui' as ui;

import 'package:isthmus_ui/src/theme/glass_painters.dart';
import 'package:material_ui/material_ui.dart';

/// How far a glass surface floats, which decides its recipe.
enum GlassDepth {
  /// Drawn on the backdrop or a sheet: a selected row. No blur.
  chrome,

  /// Floating over moving content: a toast. Blurs.
  floating,

  /// Over the whole page: a details panel, a popover.
  overlay,
}

/// One glass surface's recipe.
@immutable
class GlassRecipe {
  const GlassRecipe({
    required this.fill,
    required this.sheen,
    required this.rimLight,
    required this.rimShade,
    required this.hairline,
    required this.blur,
    required this.shadows,
  });

  /// The translucent body.
  final Color fill;

  /// The highlight washed down from the top edge.
  final Color sheen;

  /// The rim where the light catches it, and away from the light.
  final Color rimLight, rimShade;

  /// The outermost edge.
  final Color hairline;

  /// Backdrop blur sigma; zero for none.
  final double blur;

  /// Shadows cast outside the surface (never under it, where they would grey
  /// the glass).
  final List<BoxShadow> shadows;
}

final _recipes = <(Brightness, GlassDepth, double), GlassRecipe>{};

/// The [GlassRecipe] for [depth] in [scheme]; [lift] scales the shadow.
///
/// A recipe depends only on the brightness, the depth and the lift, so each
/// is built once and every surface of that kind shares it. Sharing also keeps
/// the list of shadows identical between builds. Lift is a design constant,
/// never an animated value, so the table stays a handful of entries.
GlassRecipe glassRecipe(
  ColorScheme scheme,
  GlassDepth depth, {
  double lift = 1,
}) => _recipes[(scheme.brightness, depth, lift)] ??= _buildRecipe(
  scheme.brightness,
  depth,
  lift,
);

GlassRecipe _buildRecipe(Brightness brightness, GlassDepth depth, double lift) {
  final light = brightness == Brightness.light;
  BoxShadow shadow(double alpha, double blur, double y) => BoxShadow(
    color: Colors.black.withValues(alpha: alpha),
    blurRadius: blur,
    offset: Offset(0, y),
  );
  if (light) {
    return switch (depth) {
      GlassDepth.chrome => GlassRecipe(
        fill: Colors.white.withValues(alpha: 0.66),
        sheen: Colors.white.withValues(alpha: 0.5),
        rimLight: Colors.white.withValues(alpha: 0.95),
        rimShade: Colors.white.withValues(alpha: 0.35),
        hairline: Colors.black.withValues(alpha: 0.06),
        blur: 0,
        shadows: [
          shadow(0.05, 2, 1),
          shadow(0.045 * lift, 12 * lift, 3 * lift),
        ],
      ),
      GlassDepth.floating => GlassRecipe(
        fill: Colors.white.withValues(alpha: 0.6),
        sheen: Colors.white.withValues(alpha: 0.55),
        rimLight: Colors.white,
        rimShade: Colors.white.withValues(alpha: 0.4),
        hairline: Colors.black.withValues(alpha: 0.07),
        blur: 24,
        shadows: [
          shadow(0.05, 3, 1),
          shadow(0.09 * lift, 36 * lift, 14 * lift),
        ],
      ),
      GlassDepth.overlay => GlassRecipe(
        fill: Colors.white.withValues(alpha: 0.82),
        sheen: Colors.white.withValues(alpha: 0.6),
        rimLight: Colors.white,
        rimShade: Colors.white.withValues(alpha: 0.45),
        hairline: Colors.black.withValues(alpha: 0.08),
        blur: 28,
        shadows: [
          shadow(0.06, 4, 1),
          shadow(0.11 * lift, 48 * lift, 20 * lift),
        ],
      ),
    };
  }
  return switch (depth) {
    GlassDepth.chrome => GlassRecipe(
      fill: Colors.white.withValues(alpha: 0.075),
      sheen: Colors.white.withValues(alpha: 0.06),
      rimLight: Colors.white.withValues(alpha: 0.17),
      rimShade: Colors.white.withValues(alpha: 0.03),
      hairline: Colors.black.withValues(alpha: 0.35),
      blur: 0,
      shadows: [shadow(0.35 * lift, 10 * lift, 3 * lift)],
    ),
    GlassDepth.floating => GlassRecipe(
      fill: const Color(0xFF28282B).withValues(alpha: 0.62),
      sheen: Colors.white.withValues(alpha: 0.07),
      rimLight: Colors.white.withValues(alpha: 0.2),
      rimShade: Colors.white.withValues(alpha: 0.04),
      hairline: Colors.black.withValues(alpha: 0.55),
      blur: 26,
      shadows: [shadow(0.4, 6, 2), shadow(0.5 * lift, 40 * lift, 16 * lift)],
    ),
    GlassDepth.overlay => GlassRecipe(
      fill: const Color(0xFF252528).withValues(alpha: 0.86),
      sheen: Colors.white.withValues(alpha: 0.07),
      rimLight: Colors.white.withValues(alpha: 0.2),
      rimShade: Colors.white.withValues(alpha: 0.05),
      hairline: Colors.black.withValues(alpha: 0.6),
      blur: 30,
      shadows: [shadow(0.45, 6, 2), shadow(0.6 * lift, 56 * lift, 24 * lift)],
    ),
  };
}

/// A translucent surface: a blurred view of what is behind it, a tinted body,
/// a sheen across its top and a rim catching the light from the top-left.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.depth = GlassDepth.floating,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding = EdgeInsets.zero,
    this.lift = 1,
    this.tint,
  });

  final Widget child;
  final GlassDepth depth;

  /// The surface's corners; a large radius makes a capsule.
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;

  /// Scales the cast shadow.
  final double lift;

  /// Replaces the recipe's body colour.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final recipe = glassRecipe(scheme, depth, lift: lift);
    Widget body = CustomPaint(
      painter: GlassBodyPainter(
        borderRadius: borderRadius,
        fill: tint ?? recipe.fill,
        sheen: recipe.sheen,
      ),
      foregroundPainter: GlassRimPainter(
        borderRadius: borderRadius,
        light: recipe.rimLight,
        shade: recipe.rimShade,
        hairline: recipe.hairline,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
    if (recipe.blur > 0) {
      body = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: recipe.blur, sigmaY: recipe.blur),
        child: body,
      );
    }
    body = ClipRRect(borderRadius: borderRadius, child: body);
    return CustomPaint(
      painter: OuterShadowPainter(
        borderRadius: borderRadius,
        shadows: recipe.shadows,
      ),
      child: body,
    );
  }
}
