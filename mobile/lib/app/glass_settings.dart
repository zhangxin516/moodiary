import 'dart:ui' as ui;

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

/// Feeds the app-wide glass tuning into every [MLiquidGlass] below it.
///
/// The values are stored per brightness: a pane of glass over a dark page has
/// to sit at a lower tint alpha than the same pane over a light one, otherwise
/// it reads as flat paint — which is exactly what the dark dock used to do.
class GlassSettingsScope extends StatelessWidget {
  const GlassSettingsScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tintKey = dark
        ? MoodiaryKVs.glassTintDark
        : MoodiaryKVs.glassTintLight;
    final blurKey = dark
        ? MoodiaryKVs.glassBlurDark
        : MoodiaryKVs.glassBlurLight;

    return ValueListenableBuilder<double>(
      valueListenable: tintKey.getNotifier(),
      builder: (context, tint, _) => ValueListenableBuilder<double>(
        valueListenable: blurKey.getNotifier(),
        builder: (context, blur, child) => MGlass(
          config: MGlassConfig(
            blurSigma: blur,
            tintAlpha: tint,
            saturation: 1.9,
          ),
          child: child!,
        ),
        child: child,
      ),
    );
  }
}

/// Two sliders per brightness: how much tint sits over the backdrop, and how
/// far the backdrop is blurred.
Future<void> showGlassSettingsSheet(BuildContext context) {
  // Every sheet in the app goes through MSheet: same glass, same corner radius,
  // same top inset. A raw showModalBottomSheet here used to look like a
  // different app.
  return MSheet.show<void>(
    context,
    builder: (_) => const _GlassSettingsSheet(),
  );
}

class _GlassSettingsSheet extends StatelessWidget {
  const _GlassSettingsSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.glassTitle,
              style: context.theme.typography.titleLarge.onSurface,
            ),
            const SizedBox(height: 6),
            Text(
              l10n.glassSheetHint,
              style: context.theme.typography.bodySmall.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            const _GlassPreview(),
            const SizedBox(height: 16),
            _TuningGroup(
              title: l10n.glassLightMode,
              tint: MoodiaryKVs.glassTintLight,
              blur: MoodiaryKVs.glassBlurLight,
            ),
            const SizedBox(height: 10),
            _TuningGroup(
              title: l10n.glassDarkMode,
              tint: MoodiaryKVs.glassTintDark,
              blur: MoodiaryKVs.glassBlurDark,
            ),
          ],
        ),
      ),
    );
  }
}

class _TuningGroup extends StatelessWidget {
  const _TuningGroup({
    required this.title,
    required this.tint,
    required this.blur,
  });

  final String title;
  final MoodiaryKVs<double> tint;
  final MoodiaryKVs<double> blur;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: context.theme.colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: MuiRadius.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: context.theme.typography.labelLarge.onSurfaceVariant,
            ),
            ValueListenableBuilder<double>(
              valueListenable: tint.getNotifier(),
              builder: (context, value, _) => _Slider(
                label: l10n.glassBrightness,
                value: value,
                text: '${(value * 100).round()}%',
                min: 0.04,
                max: 0.85,
                onChanged: tint.set,
              ),
            ),
            ValueListenableBuilder<double>(
              valueListenable: blur.getNotifier(),
              builder: (context, value, _) => _Slider(
                label: l10n.glassBlur,
                value: value,
                text: value.round().toString(),
                min: 0,
                max: 48,
                onChanged: blur.set,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.text,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final String text;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 52,
          child: Text(
            label,
            style: context.theme.typography.bodySmall.onSurfaceVariant,
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            text,
            textAlign: TextAlign.end,
            style: context.theme.typography.labelMedium.onSurface,
          ),
        ),
      ],
    );
  }
}

/// Live preview: what the dock and a floating card look like with the values
/// currently under the sliders, redrawn as you drag.
class _GlassPreview extends StatelessWidget {
  const _GlassPreview();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            l10n.glassPreview,
            style: context.theme.typography.labelMedium.onSurfaceVariant,
          ),
        ),
        ValueListenableBuilder<double>(
          valueListenable: MoodiaryKVs.glassTintLight.getNotifier(),
          builder: (context, lightTint, _) => ValueListenableBuilder<double>(
            valueListenable: MoodiaryKVs.glassBlurLight.getNotifier(),
            builder: (context, lightBlur, _) => ValueListenableBuilder<double>(
              valueListenable: MoodiaryKVs.glassTintDark.getNotifier(),
              builder: (context, darkTint, _) => ValueListenableBuilder<double>(
                valueListenable: MoodiaryKVs.glassBlurDark.getNotifier(),
                builder: (context, darkBlur, _) => Row(
                  children: [
                    Expanded(
                      child: _PreviewPane(
                        dark: false,
                        tint: lightTint,
                        blur: lightBlur,
                        label: l10n.glassLightMode,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _PreviewPane(
                        dark: true,
                        tint: darkTint,
                        blur: darkBlur,
                        label: l10n.glassDarkMode,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PreviewPane extends StatelessWidget {
  const _PreviewPane({
    required this.dark,
    required this.tint,
    required this.blur,
    required this.label,
  });

  final bool dark;
  final double tint;
  final double blur;
  final String label;

  // Fixed colours on purpose: the pane has to show the mode it is named after,
  // not the mode the phone happens to be in right now.
  static const _darkBase = Color(0xFF23252B);
  static const _lightBase = Color(0xFFE9EAEE);
  static const _tintTowards = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    final tone = tint.clamp(0.0, 1.0);
    final base = dark ? _darkBase : _lightBase;
    final fill = Color.lerp(base, _tintTowards, 0.10 + 0.45 * tone)!;
    final onPane = dark ? const Color(0xFFFFFFFF) : const Color(0xFF1B1C20);

    return ClipRRect(
      borderRadius: MuiRadius.lg,
      child: SizedBox(
        height: 136,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // A cheerfully busy backdrop, so blur strength is easy to judge.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF7C5CFF),
                    Color(0xFF12B5A5),
                    Color(0xFFFFB347),
                  ],
                ),
              ),
            ),

            Positioned.fill(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill.withValues(alpha: 0.18 + 0.55 * tone),
                  border: Border.all(
                    color: onPane.withValues(alpha: 0.10 + 0.20 * tone),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              top: 44,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: Color.lerp(
                    base,
                    _tintTowards,
                    0.18 + 0.4 * tone,
                  )!.withValues(alpha: 0.55 + 0.35 * tone),
                  shape: RoundedRectangleBorder(borderRadius: MuiRadius.md),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Text(
                    '1234 5678',
                    style: context.theme.typography.bodySmall.onSurface
                        .copyWith(color: onPane, fontFamily: 'monospace'),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 10,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: Color.lerp(
                    base,
                    _tintTowards,
                    0.14 + 0.4 * tone,
                  )!.withValues(alpha: 0.5 + 0.35 * tone),
                  shape: const StadiumBorder(),
                ),
                child: const SizedBox(height: 24),
              ),
            ), // Drawn last so it sits above the glass, not behind the blur.
            Positioned(
              left: 10,
              top: 8,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: Color(0xFF000000).withValues(alpha: 0.28),
                  shape: const StadiumBorder(),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    label,
                    style: context.theme.typography.labelSmall.onSurface
                        .copyWith(color: const Color(0xFFFFFFFF)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
