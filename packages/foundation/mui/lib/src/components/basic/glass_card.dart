import 'package:mui/mui.dart';

/// A card that reads as glass without paying for a backdrop blur.
///
/// The dock and the overlays blur what is behind them because there are only a
/// few of them; a scrolling list holds dozens of cards, and a `BackdropFilter`
/// per card drops frames and heats the phone. This paints the same impression —
/// a tinted pane, a lit edge, a hairline, a soft shadow — from gradients alone.
class MGlassCard extends StatelessWidget {
  const MGlassCard({
    super.key,
    required this.child,
    this.color,
    this.margin,
    this.padding,
    this.clipBehavior,
    this.onTap,
    this.onLongPress,
    this.radius = MuiRadius.lg,
  });

  final Widget child;

  /// Overrides the pane's base tint; defaults to the surface tone one step
  /// above the page.
  final Color? color;

  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final Clip? clipBehavior;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final dark = colors.brightness == Brightness.dark;
    final base =
        color ??
        (dark ? colors.surfaceContainerHigh : colors.surfaceContainerLow);
    final shape = RoundedRectangleBorder(borderRadius: radius);

    Widget pane = DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            base.withValues(alpha: dark ? 0.82 : 0.94),
            Color.lerp(
              base,
              colors.surface,
              0.45,
            )!.withValues(alpha: dark ? 0.70 : 0.90),
          ],
        ),
        shadows: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: dark ? 0.30 : 0.07),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: DecoratedBox(
        // The lit top edge: glass catches light where it faces up.
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: [
              colors.onSurface.withValues(alpha: dark ? 0.07 : 0.10),
              colors.onSurface.withValues(alpha: 0),
            ],
          ),
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: shape.copyWith(
              side: BorderSide(
                color: colors.onSurface.withValues(alpha: dark ? 0.10 : 0.06),
                width: 1 / MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          ),
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );

    if (clipBehavior == Clip.antiAlias || clipBehavior == Clip.hardEdge) {
      pane = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: pane,
      );
    }

    if (onTap != null || onLongPress != null) {
      pane = MInkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: radius,
        child: pane,
      );
    }

    return Padding(padding: margin ?? EdgeInsets.zero, child: pane);
  }
}
