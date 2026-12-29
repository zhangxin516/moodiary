import 'card_image_probe.dart';
import 'card_pack_store.dart';
import 'card_templates.dart';

/// How a card is drawn in the grid and in its detail page.
///
/// Both views share this so the tile and the page never disagree about the
/// shape of a card — that mismatch was exactly the "tile is tall, detail is
/// wide" bug.
abstract final class CardLayout {
  /// Bank/membership card proportion, used whenever nothing better is known.
  static const double landscapeAspect = 1.586;

  /// Tallest frame we allow before the picture starts floating in a lot of
  /// empty space. Photos are still drawn whole inside it (`BoxFit.contain`).
  static const double minAspect = 0.62;

  /// Widest frame we allow, for very long panoramas.
  static const double maxAspect = 2.1;

  /// Frame aspect for one card: a template face owns its ratio (1.586:1 or its
  /// reciprocal); an old photo card falls back to the pinned orientation, then
  /// to the cover's own pixel shape, then to a bank card.
  static double frameAspect(CardEntry card, {ImageSize? size}) {
    if (card.isTemplateCard) return card.faceOrientation.ratio;
    switch (card.displayOrientation) {
      case cardOrientPortrait:
        return 0.72;
      case cardOrientLandscape:
        return landscapeAspect;
    }
    if (size == null || size.height == 0) return landscapeAspect;
    return (size.width / size.height).clamp(minAspect, maxAspect);
  }

  /// Rough height share used to balance the two masonry columns. The image box
  /// dominates, and the caption is one or two lines of text.
  static double estimatedHeightFactor(CardEntry card, {ImageSize? size}) {
    final aspect = frameAspect(card, size: size);
    // 1/aspect is the image's height per unit of column width; 0.26 covers the
    // caption block plus the tile's padding.
    return 1 / aspect + 0.26;
  }
}
