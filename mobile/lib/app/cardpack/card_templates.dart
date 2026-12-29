import 'package:flutter/material.dart';

/// Card orientation. The two ratios are exactly reciprocal, so a landscape card
/// and a portrait card are the same physical shape turned 90°.
enum CardOrientation { landscape, portrait }

const double kCardLandscapeRatio = 1.586;

extension CardOrientationX on CardOrientation {
  /// Width / height.
  double get ratio => this == CardOrientation.landscape
      ? kCardLandscapeRatio
      : 1 / kCardLandscapeRatio;

  static CardOrientation parse(String raw) =>
      raw == 'portrait' ? CardOrientation.portrait : CardOrientation.landscape;

  String get id => this == CardOrientation.portrait ? 'portrait' : 'landscape';
}

/// How the background skin is drawn under the text layer.
enum CardSkinStyle {
  /// Flat gradient with a hairline edge.
  plain,

  /// Gradient plus a soft diagonal light sweep.
  sheen,

  /// Gradient with large soft blobs.
  blobs,

  /// Concentric arcs, quiet and corporate.
  arcs,

  /// Blueprint grid with corner brackets.
  grid,

  /// Translucent panes over a wash (glassmorphism).
  glass,

  /// Ticket perforations and dashed guides (membership).
  ticket,

  /// Header band and rules (simplified ID).
  badge,

  /// Layered mesh gradient: three off-centre glows.
  mesh,

  /// Two wide diagonal colour bands.
  stripe,

  /// Halftone dot field fading out.
  dots,

  /// Fine metallic diagonal lines (foil).
  foil,
}

/// One built-in card face.
///
/// The template only owns the *skin*: colours, decoration and the ink colours
/// used by the text layer. No text is baked into the background, so the same
/// template renders any card.
class CardTemplate {
  const CardTemplate({
    required this.id,
    required this.nameKey,
    required this.orientation,
    required this.style,
    required this.startColor,
    required this.endColor,
    required this.inkColor,
    required this.mutedInkColor,
    this.accentColor,
    this.darkBackground = true,
  });

  final String id;

  /// Key of the localized display name (see `app_*.i18n.json`).
  final String nameKey;
  final CardOrientation orientation;
  final CardSkinStyle style;

  final Color startColor;
  final Color endColor;

  /// Text colour for the primary lines and for the secondary ones.
  final Color inkColor;
  final Color mutedInkColor;

  /// Optional accent used by decorations and the barcode slot.
  final Color? accentColor;

  /// Whether the skin is dark (the detail page draws its chrome accordingly).
  final bool darkBackground;

  static const List<CardTemplate> all = [
    // ── landscape ────────────────────────────────────────────────────────────
    CardTemplate(
      id: 'ls_midnight',
      nameKey: 'cardTplMidnight',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.sheen,
      startColor: Color(0xFF0E1116),
      endColor: Color(0xFF232D3B),
      inkColor: Color(0xFFF2F5F9),
      mutedInkColor: Color(0xFFA9B4C2),
      accentColor: Color(0xFF6E8BFF),
    ),
    CardTemplate(
      id: 'ls_paper',
      nameKey: 'cardTplPaper',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.plain,
      startColor: Color(0xFFFBF9F5),
      endColor: Color(0xFFEDE6DA),
      inkColor: Color(0xFF2A2723),
      mutedInkColor: Color(0xFF6E675E),
      accentColor: Color(0xFFB08968),
      darkBackground: false,
    ),
    CardTemplate(
      id: 'ls_aurora',
      nameKey: 'cardTplAurora',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.blobs,
      startColor: Color(0xFF2B4BF2),
      endColor: Color(0xFF8C3FE4),
      inkColor: Color(0xFFFFFFFF),
      mutedInkColor: Color(0xFFD8D6FF),
      accentColor: Color(0xFF63E6FF),
    ),
    CardTemplate(
      id: 'ls_slate',
      nameKey: 'cardTplSlate',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.arcs,
      startColor: Color(0xFF3A3F45),
      endColor: Color(0xFF1F2327),
      inkColor: Color(0xFFF4F5F7),
      mutedInkColor: Color(0xFFAEB4BB),
      accentColor: Color(0xFFC9A572),
    ),
    CardTemplate(
      id: 'ls_frost',
      nameKey: 'cardTplFrost',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.glass,
      startColor: Color(0xFF2F5F6E),
      endColor: Color(0xFF4B3A78),
      inkColor: Color(0xFFFFFFFF),
      mutedInkColor: Color(0xFFD6E4EA),
      accentColor: Color(0xFF9BE3FF),
    ),
    CardTemplate(
      id: 'ls_grid',
      nameKey: 'cardTplGrid',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.grid,
      startColor: Color(0xFF07131F),
      endColor: Color(0xFF0E2333),
      inkColor: Color(0xFFEAF6FF),
      mutedInkColor: Color(0xFF8FB6CC),
      accentColor: Color(0xFF35E0D0),
    ),

    CardTemplate(
      id: 'ls_obsidian',
      nameKey: 'cardTplObsidian',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.foil,
      startColor: Color(0xFF0F0F10),
      endColor: Color(0xFF26221C),
      inkColor: Color(0xFFF7F2E7),
      mutedInkColor: Color(0xFFBDB2A0),
      accentColor: Color(0xFFD9B675),
    ),
    CardTemplate(
      id: 'ls_stripe',
      nameKey: 'cardTplStripe',
      orientation: CardOrientation.landscape,
      style: CardSkinStyle.stripe,
      startColor: Color(0xFF123C46),
      endColor: Color(0xFF0B242B),
      inkColor: Color(0xFFF2FAFC),
      mutedInkColor: Color(0xFFA9C7D0),
      accentColor: Color(0xFFE8B96B),
    ),

    // ── portrait ─────────────────────────────────────────────────────────────
    CardTemplate(
      id: 'pt_ticket',
      nameKey: 'cardTplTicket',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.ticket,
      startColor: Color(0xFF123A32),
      endColor: Color(0xFF1E5A4C),
      inkColor: Color(0xFFF1F8F5),
      mutedInkColor: Color(0xFFA8C7BC),
      accentColor: Color(0xFFE4C978),
    ),
    CardTemplate(
      id: 'pt_id',
      nameKey: 'cardTplId',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.badge,
      startColor: Color(0xFFF4F6F9),
      endColor: Color(0xFFE3E9F1),
      inkColor: Color(0xFF1F2933),
      mutedInkColor: Color(0xFF5F6B7A),
      accentColor: Color(0xFF2F6FB5),
      darkBackground: false,
    ),
    CardTemplate(
      id: 'pt_ink',
      nameKey: 'cardTplInk',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.sheen,
      startColor: Color(0xFF141414),
      endColor: Color(0xFF2A2A2A),
      inkColor: Color(0xFFF5F5F5),
      mutedInkColor: Color(0xFF9E9E9E),
      accentColor: Color(0xFFD8C38A),
    ),
    CardTemplate(
      id: 'pt_sunrise',
      nameKey: 'cardTplSunrise',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.blobs,
      startColor: Color(0xFFFFB37A),
      endColor: Color(0xFFE4586F),
      inkColor: Color(0xFFFFFFFF),
      mutedInkColor: Color(0xFFFFE3D6),
      accentColor: Color(0xFFFFF1B8),
    ),
    CardTemplate(
      id: 'pt_lagoon',
      nameKey: 'cardTplLagoon',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.mesh,
      startColor: Color(0xFF0E3A44),
      endColor: Color(0xFF12305F),
      inkColor: Color(0xFFEFF9FB),
      mutedInkColor: Color(0xFFA6C3CC),
      accentColor: Color(0xFF6FE3D2),
    ),
    CardTemplate(
      id: 'pt_lilac',
      nameKey: 'cardTplLilac',
      orientation: CardOrientation.portrait,
      style: CardSkinStyle.dots,
      startColor: Color(0xFF5B4B8A),
      endColor: Color(0xFF2C2A46),
      inkColor: Color(0xFFF6F2FF),
      mutedInkColor: Color(0xFFC6BEDF),
      accentColor: Color(0xFFE0C3FF),
    ),
  ];

  static CardTemplate? byId(String id) {
    for (final template in all) {
      if (template.id == id) return template;
    }
    return null;
  }

  /// The template a card falls back to when it has none (old photo cards, or a
  /// card made before templates existed).
  static CardTemplate fallback(CardOrientation orientation) =>
      all.firstWhere((template) => template.orientation == orientation);

  static List<CardTemplate> of(CardOrientation orientation) => [
    for (final template in all)
      if (template.orientation == orientation) template,
  ];
}
