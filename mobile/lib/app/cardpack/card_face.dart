import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'card_templates.dart';

/// Everything the face needs, independent of where it is stored.
class CardFaceData {
  const CardFaceData({
    required this.orientation,
    required this.templateId,
    this.title = '',
    this.subtitle = '',
    this.issuer = '',
    this.holderName = '',
    this.number = '',
    this.expiry = '',
    this.barcode = '',
    this.backgroundPath = '',
    this.photoPath = '',
    this.showText = true,
    this.inkOverride,
  });

  final CardOrientation orientation;
  final String templateId;
  final String title;
  final String subtitle;
  final String issuer;
  final String holderName;
  final String number;
  final String expiry;
  final String barcode;

  /// A skin image the user brought in (externally generated or their own).
  final String backgroundPath;

  /// Legacy cards: a photo used as the background when there is no skin.
  final String photoPath;

  /// Cover-only mode: the face draws the picture and nothing else.
  final bool showText;

  /// Forces the text colour instead of the template's own ink. Custom skins are
  /// arbitrary pictures, so a fixed template ink can end up unreadable.
  final Color? inkOverride;

  bool get hasBackground =>
      backgroundPath.trim().isNotEmpty || photoPath.trim().isNotEmpty;

  String get backgroundFile =>
      backgroundPath.trim().isNotEmpty ? backgroundPath : photoPath;

  CardTemplate get template =>
      CardTemplate.byId(templateId) ?? CardTemplate.fallback(orientation);
}

/// A card face: a background skin with the info layer drawn on top by Flutter.
///
/// The frame always uses the template ratio (1.586:1 or 1:1.586), so the grid
/// tile, the compose preview and the detail page show exactly the same card.
class CardFace extends StatelessWidget {
  const CardFace({super.key, required this.data, this.radius});

  final CardFaceData data;

  /// Corner radius; defaults to a proportion of the card's own width.
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    final template = data.template;
    return AspectRatio(
      aspectRatio: template.orientation.ratio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final radiusValue =
              radius ?? BorderRadius.circular(math.max(10, width * 0.055));
          return ClipRRect(
            borderRadius: radiusValue,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (data.hasBackground)
                  _SkinImage(path: data.backgroundFile, fallback: template)
                else
                  CustomPaint(painter: _SkinPainter(template)),
                // A hairline keeps light skins from melting into a light page.
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radiusValue,
                    border: Border.all(
                      color: template.darkBackground
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.black.withValues(alpha: 0.08),
                      width: 1,
                    ),
                  ),
                ),
                // A scrim behind the text when the user forced a text colour:
                // light ink on a light skin (or dark ink on a dark one) is the
                // exact case this feature exists for. It only darkens/lightens
                // the two bands the text lives in, so the picture keeps its
                // middle instead of being washed over.
                if (data.showText && data.inkOverride != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: () {
                          final light =
                              data.inkOverride!.computeLuminance() > 0.5;
                          final tint = light
                              ? Colors.black.withValues(alpha: 0.30)
                              : Colors.white.withValues(alpha: 0.30);
                          return [
                            tint,
                            Colors.transparent,
                            Colors.transparent,
                            tint,
                          ];
                        }(),
                        stops: const [0, 0.34, 0.66, 1],
                      ),
                    ),
                  ),
                if (data.showText)
                  _InfoLayer(data: data, template: template, width: width),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// User-supplied skin: cropped to the card ratio with `cover`, never stretched.
class _SkinImage extends StatelessWidget {
  const _SkinImage({required this.path, required this.fallback});

  final String path;
  final CardTemplate fallback;

  @override
  Widget build(BuildContext context) {
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (context, _, _) =>
          CustomPaint(painter: _SkinPainter(fallback)),
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        return CustomPaint(painter: _SkinPainter(fallback));
      },
    );
  }
}

/// The text layer. All sizes derive from the card's own width, so a 100 dp
/// thumbnail and a full-page preview line up exactly.
class _InfoLayer extends StatelessWidget {
  const _InfoLayer({
    required this.data,
    required this.template,
    required this.width,
  });

  final CardFaceData data;
  final CardTemplate template;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scale = (width / (template.orientation.ratio >= 1 ? 340 : 220)).clamp(
      0.5,
      2.4,
    );
    final pad = 18.0 * scale;
    // A picked colour overrides the template's ink; the muted tone is derived
    // from it so secondary lines keep the same hue instead of drifting.
    final ink = data.inkOverride ?? template.inkColor;
    final muted = data.inkOverride == null
        ? template.mutedInkColor
        : ink.withValues(alpha: 0.78);
    final accent = data.inkOverride ?? template.accentColor ?? ink;
    // On a photo or a generated skin there is no guaranteed contrast, so the
    // text gets a soft shadow. It is invisible on clean templates and saves the
    // numbers on busy backgrounds.
    final shadow = data.inkOverride != null || data.hasBackground
        ? [
            Shadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 3 * scale,
              offset: Offset(0, 1 * scale),
            ),
          ]
        : null;

    final title = data.title.trim();
    final subtitle = data.subtitle.trim();
    final issuer = data.issuer.trim();
    final holder = data.holderName.trim();
    final number = data.number.trim();
    final expiry = data.expiry.trim();
    final barcode = data.barcode.trim();

    return DefaultTextStyle(
      // Every line below inherits this unless it sets its own shadow, which is
      // none of them — so one wrapper gives the whole face its contrast pass.
      style: TextStyle(shadows: shadow),
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title.isNotEmpty)
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 19 * scale,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                      if (subtitle.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.only(top: 3 * scale),
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: muted,
                              fontSize: 11.5 * scale,
                              height: 1.2,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (issuer.isNotEmpty) ...[
                  SizedBox(width: 8 * scale),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width * 0.34),
                    child: Text(
                      issuer,
                      textAlign: TextAlign.right,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: muted,
                        fontSize: 11 * scale,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const Spacer(),
            if (number.isNotEmpty)
              Text(
                _groupNumber(number),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 17 * scale,
                  height: 1.1,
                  letterSpacing: 1.6 * scale,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            SizedBox(height: 6 * scale),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (holder.isNotEmpty)
                        Text(
                          holder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 12 * scale,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.4,
                          ),
                        ),
                      if (expiry.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.only(top: 2 * scale),
                          child: Text(
                            expiry,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: muted,
                              fontSize: 10.5 * scale,
                              height: 1.2,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (barcode.isNotEmpty) ...[
                  SizedBox(width: 10 * scale),
                  _BarcodeSlot(
                    text: barcode,
                    color: ink,
                    accent: accent,
                    scale: scale,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// "6222021234567890" → "6222 0212 3456 7890"; anything unusual is left alone.
  static String _groupNumber(String raw) {
    final digits = raw.replaceAll(RegExp(r'\s+'), '');
    if (!RegExp(r'^[0-9]{12,20}$').hasMatch(digits)) return raw;
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && i % 4 == 0) buffer.write(' ');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}

/// Barcode slot. The real encoder is a later drop-in (see `CardFace.barcode`),
/// but the slot already takes exactly the space a code needs, so a card looks
/// finished with one and clean without.
class _BarcodeSlot extends StatelessWidget {
  const _BarcodeSlot({
    required this.text,
    required this.color,
    required this.accent,
    required this.scale,
  });

  final String text;
  final Color color;
  final Color accent;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final width = 78.0 * scale;
    final height = 30.0 * scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: width,
          height: height,
          child: CustomPaint(
            painter: _BarcodePainter(text: text, color: color, accent: accent),
          ),
        ),
        SizedBox(height: 2 * scale),
        SizedBox(
          width: width,
          child: Text(
            text,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color.withValues(alpha: 0.75),
              fontSize: 7.5 * scale,
              letterSpacing: 0.6,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _BarcodePainter extends CustomPainter {
  const _BarcodePainter({
    required this.text,
    required this.color,
    required this.accent,
  });

  final String text;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    // Deterministic bar pattern from the content: stable between rebuilds, and
    // clearly a placeholder until a real Code128 encoder lands.
    var seed = 0;
    for (final unit in text.codeUnits) {
      seed = (seed * 31 + unit) & 0x7fffffff;
    }
    final paint = Paint()..color = color;
    final bars = math.max(18, math.min(46, text.length * 3));
    final slot = size.width / bars;
    var x = 0.0;
    var index = seed;
    for (var i = 0; i < bars; i++) {
      index = (index * 1103515245 + 12345) & 0x7fffffff;
      final wide = index % 3 == 0;
      final barWidth = wide ? slot * 0.8 : slot * 0.45;
      if (index % 5 != 0) {
        canvas.drawRect(Rect.fromLTWH(x, 0, barWidth, size.height), paint);
      }
      x += slot;
    }
    // A thin accent line under the code keeps it readable on dark skins.
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - 1.5, size.width, 1.5),
      Paint()..color = accent.withValues(alpha: 0.6),
    );
  }

  @override
  bool shouldRepaint(_BarcodePainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.color != color ||
      oldDelegate.accent != accent;
}

/// The background skin: gradient plus one decoration, all from the template.
class _SkinPainter extends CustomPainter {
  const _SkinPainter(this.template);

  final CardTemplate template;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final accent = template.accentColor ?? template.inkColor;

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [template.startColor, template.endColor],
        ).createShader(rect),
    );

    switch (template.style) {
      case CardSkinStyle.plain:
        _hairline(canvas, size, accent.withValues(alpha: 0.18));
      case CardSkinStyle.sheen:
        final sweep = Path()
          ..moveTo(size.width * 0.42, 0)
          ..lineTo(size.width * 0.78, 0)
          ..lineTo(size.width * 0.52, size.height)
          ..lineTo(size.width * 0.16, size.height)
          ..close();
        canvas.drawPath(
          sweep,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.12),
                Colors.white.withValues(alpha: 0.02),
              ],
            ).createShader(rect),
        );
        _hairline(canvas, size, accent.withValues(alpha: 0.30));
      case CardSkinStyle.blobs:
        _blob(
          canvas,
          Offset(size.width * 0.86, size.height * 0.18),
          size.width * 0.34,
          accent.withValues(alpha: 0.35),
        );
        _blob(
          canvas,
          Offset(size.width * 0.12, size.height * 0.92),
          size.width * 0.42,
          Colors.white.withValues(alpha: 0.10),
        );
      case CardSkinStyle.arcs:
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = accent.withValues(alpha: 0.22);
        for (var i = 1; i <= 4; i++) {
          canvas.drawCircle(
            Offset(size.width * 0.92, size.height * 0.1),
            size.width * 0.18 * i,
            stroke,
          );
        }
      case CardSkinStyle.grid:
        final line = Paint()
          ..strokeWidth = 1
          ..color = accent.withValues(alpha: 0.10);
        final step = size.width / 14;
        for (var x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
        }
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        }
        final bracket = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = accent.withValues(alpha: 0.55);
        final inset = size.width * 0.05;
        final arm = size.width * 0.06;
        canvas.drawPath(
          Path()
            ..moveTo(inset, inset + arm)
            ..lineTo(inset, inset)
            ..lineTo(inset + arm, inset),
          bracket,
        );
        canvas.drawPath(
          Path()
            ..moveTo(size.width - inset - arm, size.height - inset)
            ..lineTo(size.width - inset, size.height - inset)
            ..lineTo(size.width - inset, size.height - inset - arm),
          bracket,
        );
      case CardSkinStyle.glass:
        final panes = [
          Rect.fromLTWH(
            size.width * 0.06,
            size.height * 0.58,
            size.width * 0.44,
            size.height * 0.26,
          ),
          Rect.fromLTWH(
            size.width * 0.56,
            size.height * 0.14,
            size.width * 0.38,
            size.height * 0.34,
          ),
        ];
        for (final pane in panes) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(pane, Radius.circular(size.width * 0.03)),
            Paint()..color = Colors.white.withValues(alpha: 0.10),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(pane, Radius.circular(size.width * 0.03)),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = Colors.white.withValues(alpha: 0.22),
          );
        }
      case CardSkinStyle.ticket:
        final holePaint = Paint()..color = Colors.black.withValues(alpha: 0.28);
        for (var i = 0; i < 5; i++) {
          canvas.drawCircle(
            Offset(size.width * 0.5, size.height * (0.16 + i * 0.16)),
            size.width * 0.012,
            holePaint,
          );
        }
        final dash = Paint()
          ..strokeWidth = 1
          ..color = accent.withValues(alpha: 0.35);
        for (var x = size.width * 0.06; x < size.width * 0.94; x += 10) {
          canvas.drawLine(
            Offset(x, size.height * 0.34),
            Offset(x + 5, size.height * 0.34),
            dash,
          );
        }
      case CardSkinStyle.badge:
        canvas.drawRect(
          Rect.fromLTWH(0, 0, size.width, size.height * 0.17),
          Paint()..color = accent.withValues(alpha: 0.16),
        );
        canvas.drawRect(
          Rect.fromLTWH(
            size.width * 0.06,
            size.height * 0.17,
            size.width * 0.88,
            1,
          ),
          Paint()..color = accent.withValues(alpha: 0.35),
        );
      case CardSkinStyle.mesh:
        // Three off-centre glows: deeper than blobs, closer to a mesh gradient.
        _blob(
          canvas,
          Offset(size.width * 0.16, size.height * 0.12),
          size.width * 0.55,
          Color.lerp(
            template.endColor,
            Colors.white,
            0.35,
          )!.withValues(alpha: 0.30),
        );
        _blob(
          canvas,
          Offset(size.width * 0.92, size.height * 0.22),
          size.width * 0.48,
          accent.withValues(alpha: 0.34),
        );
        _blob(
          canvas,
          Offset(size.width * 0.62, size.height * 1.02),
          size.width * 0.62,
          template.startColor.withValues(alpha: 0.55),
        );
      case CardSkinStyle.stripe:
        final band = Paint()..color = Colors.white.withValues(alpha: 0.06);
        final band2 = Paint()..color = accent.withValues(alpha: 0.10);
        canvas.drawPath(
          Path()
            ..moveTo(size.width * 0.52, 0)
            ..lineTo(size.width * 0.78, 0)
            ..lineTo(size.width * 0.34, size.height)
            ..lineTo(size.width * 0.08, size.height)
            ..close(),
          band,
        );
        canvas.drawPath(
          Path()
            ..moveTo(size.width * 0.84, 0)
            ..lineTo(size.width * 0.92, 0)
            ..lineTo(size.width * 0.48, size.height)
            ..lineTo(size.width * 0.40, size.height)
            ..close(),
          band2,
        );
        _hairline(canvas, size, accent.withValues(alpha: 0.35));
      case CardSkinStyle.dots:
        final dot = Paint()..color = Colors.white.withValues(alpha: 0.10);
        final radius = size.width * 0.008;
        final step = size.width * 0.045;
        for (var y = step / 2; y < size.height; y += step) {
          // Fade the field out towards the text side.
          final fade = 1 - (y / size.height) * 0.75;
          dot.color = Colors.white.withValues(alpha: 0.12 * fade);
          for (var x = step / 2; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), radius, dot);
          }
        }
        _blob(
          canvas,
          Offset(size.width * 0.85, size.height * 0.05),
          size.width * 0.5,
          accent.withValues(alpha: 0.22),
        );
      case CardSkinStyle.foil:
        // Fine metallic diagonals: the "expensive" look, cheap to draw.
        final foil = Paint()
          ..strokeWidth = 1
          ..color = accent.withValues(alpha: 0.22);
        final gap = size.width * 0.055;
        for (var x = -size.height; x < size.width; x += gap) {
          canvas.drawLine(
            Offset(x, size.height),
            Offset(x + size.height * 0.45, 0),
            foil,
          );
        }
        final arc = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent.withValues(alpha: 0.45);
        canvas.drawArc(
          Rect.fromCircle(
            center: Offset(size.width * 0.92, size.height * 0.06),
            radius: size.width * 0.22,
          ),
          3.34,
          1.2,
          false,
          arc,
        );
        _hairline(canvas, size, accent.withValues(alpha: 0.45));
    }

    // Legibility pass, applied to every skin: a whisper of shade at the bottom
    // so the number always sits on something, and light at the top edge.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(
              alpha: template.darkBackground ? 0.05 : 0.0,
            ),
            Colors.transparent,
            (template.darkBackground ? Colors.black : Colors.black).withValues(
              alpha: template.darkBackground ? 0.22 : 0.06,
            ),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
  }

  void _blob(Canvas canvas, Offset center, double radius, Color color) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  void _hairline(Canvas canvas, Size size, Color color) {
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - 2, size.width, 2),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_SkinPainter oldDelegate) =>
      oldDelegate.template.id != template.id;
}
