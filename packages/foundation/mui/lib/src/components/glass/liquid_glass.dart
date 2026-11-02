import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:mui/mui.dart';

/// How strongly the glass refracts, lit and tinted: the material behind a
/// dock, a lens, or any floating chrome that floats over content.
@immutable
class MLiquidGlassStyle {
  const MLiquidGlassStyle({
    this.blurSigma = 26,
    this.saturation = 1.9,
    this.tintAlpha = 0.30,
    this.rimAlpha = 0.85,
    this.glowAlpha = 0.12,
    this.glowReach = 28,
  });

  /// Blur of the backdrop, in logical pixels.
  final double blurSigma;

  /// Backdrop saturation; 1 leaves it alone.
  final double saturation;

  /// Alpha of the fill that sits over the backdrop, in 0..1.
  final double tintAlpha;

  /// Alpha of the lit rim along the top edge, in 0..1.
  final double rimAlpha;

  /// Peak alpha of the light a press leaves on the glass.
  final double glowAlpha;

  /// Radius of that light, in logical pixels.
  final double glowReach;

  MLiquidGlassStyle copyWith({
    double? blurSigma,
    double? saturation,
    double? tintAlpha,
    double? rimAlpha,
    double? glowAlpha,
    double? glowReach,
  }) {
    return MLiquidGlassStyle(
      blurSigma: blurSigma ?? this.blurSigma,
      saturation: saturation ?? this.saturation,
      tintAlpha: tintAlpha ?? this.tintAlpha,
      rimAlpha: rimAlpha ?? this.rimAlpha,
      glowAlpha: glowAlpha ?? this.glowAlpha,
      glowReach: glowReach ?? this.glowReach,
    );
  }

  /// The bar's own material: lightly tinted, so the page shows through it.
  static const MLiquidGlassStyle dock = MLiquidGlassStyle();

  /// A lifted lens: clearer than the bar around it, and brighter at the edge.
  static const MLiquidGlassStyle lens = MLiquidGlassStyle(
    blurSigma: 12,
    saturation: 1.9,
    tintAlpha: 0.16,
    rimAlpha: 0.7,
    glowAlpha: 0.08,
    glowReach: 20,
  );

  @override
  bool operator ==(Object other) =>
      other is MLiquidGlassStyle &&
      other.blurSigma == blurSigma &&
      other.saturation == saturation &&
      other.tintAlpha == tintAlpha &&
      other.rimAlpha == rimAlpha &&
      other.glowAlpha == glowAlpha &&
      other.glowReach == glowReach;

  @override
  int get hashCode => Object.hash(
    blurSigma,
    saturation,
    tintAlpha,
    rimAlpha,
    glowAlpha,
    glowReach,
  );
}

/// The light a press leaves on a glass surface, as the finger moves.
@immutable
class MLiquidGlassGlow {
  const MLiquidGlassGlow({
    required this.center,
    required this.reach,
    required this.strength,
  });

  static const MLiquidGlassGlow none = MLiquidGlassGlow(
    center: Offset.zero,
    reach: 0,
    strength: 0,
  );

  final Offset center;
  final double reach;

  /// 0..1; a press fades it in, a release fades it out and spreads [reach].
  final double strength;

  MLiquidGlassGlow copyWith({
    Offset? center,
    double? reach,
    double? strength,
  }) {
    return MLiquidGlassGlow(
      center: center ?? this.center,
      reach: reach ?? this.reach,
      strength: strength ?? this.strength,
    );
  }
}

/// Frosted, lit glass drawn over whatever scrolls under it.
///
/// The backdrop is blurred and saturated, a tint sits on it, and a rim of
/// light follows the shape's top edge. When [glow] is given the pointer's
/// light is added to it.
class MLiquidGlass extends StatelessWidget {
  const MLiquidGlass({
    super.key,
    required this.child,
    this.shape,
    this.style = MLiquidGlassStyle.dock,
    this.tint,
    this.glow,
    this.lift = 1,
  });

  final Widget child;

  /// Defaults to a fully round pill.
  final OutlinedBorder? shape;

  final MLiquidGlassStyle style;

  /// Overrides the fill over the backdrop.
  final Color? tint;

  final MLiquidGlassGlow? glow;

  /// 0..1; scales the rim and the fill as a lens lifts.
  final double lift;

  @override
  Widget build(BuildContext context) {
    final scheme = context.theme.colors;
    final dark = scheme.brightness == Brightness.dark;
    // The app-wide tuning (settings > glass) wins over the per-surface default,
    // so every pane of glass breathes together.
    final tuning = MGlass.of(context);
    final surface = shape ?? const StadiumBorder();
    final raw =
        tint ?? (dark ? scheme.surfaceContainerHigh : scheme.surfaceContainer);
    // The tuning value is a brightness, not an opacity: raise it and the pane
    // both lightens and thickens, which is what "less black glass" means here.
    final tone = tuning.tintAlpha.clamp(0.0, 1.0);
    final lightRole = dark ? scheme.onSurface : scheme.surface;
    final base = Color.lerp(raw, lightRole, tone * 0.22)!;
    final fillAlpha =
        (0.18 + 0.55 * tone) * (1 - 0.35 * lift.clamp(0.0, 1.0));
    final side = BorderSide(
      color: dark
          ? scheme.onSurface.withValues(alpha: 0.16)
          : scheme.outlineVariant.withValues(alpha: 0.7),
      width: 1 / MediaQuery.devicePixelRatioOf(context),
    );

    return CustomPaint(
      painter: _ShadowPainter(
        shape: surface,
        textDirection: Directionality.maybeOf(context),
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(
              alpha: (dark ? 0.36 : 0.12) * lift.clamp(0.0, 1.0),
            ),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: scheme.shadow.withValues(
              alpha: (dark ? 0.2 : 0.06) * lift.clamp(0.0, 1.0),
            ),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: surface),
        child: BackdropFilter(
          filter: _filter(style, tuning.blurSigma),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: base.withValues(alpha: fillAlpha),
                    shape: surface.copyWith(side: side),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _RimPainter(
                      shape: surface,
                      textDirection: Directionality.maybeOf(context),
                      rimAlpha: style.rimAlpha,
                      glow: glow ?? MLiquidGlassGlow.none,
                      glowAlpha: style.glowAlpha,
                      glowReach: style.glowReach,
                      brightness: scheme.brightness,
                      scheme: scheme,
                    ),
                  ),
                ),
              ),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

ui.ImageFilter _filter(MLiquidGlassStyle style, double blurSigma) {
  final blur = ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma);
  if (style.saturation == 1) return blur;
  return ui.ImageFilter.compose(
    outer: _saturate(style.saturation),
    inner: blur,
  );
}

ui.ColorFilter _saturate(double s) {
  const lumR = 0.213, lumG = 0.715, lumB = 0.072;
  return ui.ColorFilter.matrix(<double>[
    lumR + s * (1 - lumR),
    lumG * (1 - s),
    lumB * (1 - s),
    0,
    0,
    lumR * (1 - s),
    lumG + s * (1 - lumG),
    lumB * (1 - s),
    0,
    0,
    lumR * (1 - s),
    lumG * (1 - s),
    lumB + s * (1 - lumB),
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);
}

/// The lit rim along the top of the shape and, under a finger, a soft pool of
/// light that fades away from it.
class _RimPainter extends CustomPainter {
  const _RimPainter({
    required this.shape,
    required this.textDirection,
    required this.rimAlpha,
    required this.glow,
    required this.glowAlpha,
    required this.glowReach,
    required this.brightness,
    required this.scheme,
  });

  final ShapeBorder shape;
  final TextDirection? textDirection;
  final double rimAlpha;
  final MLiquidGlassGlow glow;
  final double glowAlpha;
  final double glowReach;
  final Brightness brightness;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    // Specular light: the scheme's lightest role in either mode, so the rim
    // stays a highlight instead of a hardcoded colour.
    final light = brightness == Brightness.dark
        ? scheme.onSurface
        : scheme.surface;

    if (glow.strength > 0.001 && glowReach > 0) {
      final pool = Paint()
        ..shader = ui.Gradient.radial(
          glow.center,
          glowReach,
          <Color>[
            light.withValues(alpha: glowAlpha * glow.strength),
            light.withValues(alpha: 0),
          ],
        );
      canvas
        ..save()
        ..clipPath(path)
        ..drawRect(rect, pool)
        ..restore();
    }

    final wash = Paint()
      ..shader = ui.Gradient.linear(
        rect.topCenter,
        rect.center,
        <Color>[
          light.withValues(alpha: rimAlpha * 0.16),
          light.withValues(alpha: 0),
        ],
      );
    canvas
      ..save()
      ..clipPath(path)
      ..drawRect(rect, wash)
      ..restore();

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = ui.Gradient.linear(
        rect.topCenter,
        rect.bottomCenter,
        <Color>[
          light.withValues(alpha: rimAlpha * 0.9),
          light.withValues(alpha: rimAlpha * 0.12),
          light.withValues(alpha: 0),
        ],
        <double>[0, 0.45, 1],
      );
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(_RimPainter oldDelegate) =>
      oldDelegate.rimAlpha != rimAlpha ||
      oldDelegate.glow != glow ||
      oldDelegate.glowAlpha != glowAlpha ||
      oldDelegate.glowReach != glowReach ||
      oldDelegate.brightness != brightness ||
      oldDelegate.shape != shape;
}

/// Paints [shadows] outside [shape] without clipping them away.
class _ShadowPainter extends CustomPainter {
  const _ShadowPainter({
    required this.shape,
    required this.shadows,
    this.textDirection,
  });

  final ShapeBorder shape;
  final List<BoxShadow> shadows;
  final TextDirection? textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (shadows.isEmpty) return;
    final rect = Offset.zero & size;
    final body = shape.getOuterPath(rect, textDirection: textDirection);

    var reach = 0.0;
    for (final shadow in shadows) {
      reach = math.max(
        reach,
        3 * (shadow.blurSigma) + shadow.spreadRadius + shadow.offset.distance,
      );
    }
    canvas
      ..save()
      ..clipPath(
        Path.combine(
          PathOperation.difference,
          Path()..addRect(rect.inflate(reach + 1)),
          body,
        ),
      );
    for (final shadow in shadows) {
      canvas.drawPath(
        shape.getOuterPath(
          rect.shift(shadow.offset).inflate(shadow.spreadRadius),
          textDirection: textDirection,
        ),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowPainter oldDelegate) =>
      oldDelegate.shape != shape || !listEquals(oldDelegate.shadows, shadows);
}





