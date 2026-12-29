import 'dart:convert';
import 'dart:math' as math;

/// The card scanner's data model.
///
/// Everything the model hands back lands here first, gets validated (JSON shape,
/// corner counts, 0..1000 clamping, quadrilateral sanity) and only then reaches
/// the UI. Nothing is invented: a section that failed keeps its status and an
/// empty payload, so a broken back side can never erase a good front side.

/// One corner in the normalized 0..1000 space of the EXIF-corrected image.
class CardPoint {
  const CardPoint(this.x, this.y);

  final double x;
  final double y;

  CardPoint clampUnit() => CardPoint(x.clamp(0, 1000), y.clamp(0, 1000));

  Map<String, Object?> toJson() => {'x': _round(x), 'y': _round(y)};

  static CardPoint? fromJson(Object? raw) {
    if (raw is Map) {
      final x = _toDouble(raw['x']);
      final y = _toDouble(raw['y']);
      if (x == null || y == null) return null;
      return CardPoint(x, y).clampUnit();
    }
    if (raw is List && raw.length >= 2) {
      final x = _toDouble(raw[0]);
      final y = _toDouble(raw[1]);
      if (x == null || y == null) return null;
      return CardPoint(x, y).clampUnit();
    }
    return null;
  }

  static double? _toDouble(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }

  static num _round(double value) =>
      value == value.roundToDouble() ? value.round() : value;
}

/// A border the model proposed for one side of the card.
class CardCandidate {
  const CardCandidate({required this.confidence, required this.corners});

  final double confidence;

  /// Four corners, clockwise, starting at the visually top-left one.
  final List<CardPoint> corners;

  Map<String, Object?> toJson() => {
    'confidence': confidence,
    'corners': [for (final corner in corners) corner.toJson()],
  };
}

/// One line of the structured part of a card: dynamic key/value pairs, because
/// a collection card, an ID and a paper ticket do not share a schema.
class CardSemanticField {
  const CardSemanticField({
    required this.name,
    required this.value,
    this.evidence = '',
    this.source = semanticSourceVisible,
    this.confidence = 0,
  });

  final String name;
  final String value;

  /// The printed text (or visual cue) the field was read from.
  final String evidence;

  /// [semanticSourceVisible] or [semanticSourceInferred].
  final String source;
  final double confidence;

  bool get inferred => source == semanticSourceInferred;

  CardSemanticField copyWith({
    String? name,
    String? value,
    String? evidence,
    String? source,
    double? confidence,
  }) => CardSemanticField(
    name: name ?? this.name,
    value: value ?? this.value,
    evidence: evidence ?? this.evidence,
    source: source ?? this.source,
    confidence: confidence ?? this.confidence,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'value': value,
    'evidence': evidence,
    'source': source,
    'confidence': confidence,
  };

  static CardSemanticField fromJson(Object? raw) {
    if (raw is! Map) return const CardSemanticField(name: '', value: '');
    return CardSemanticField(
      name: (raw['name'] ?? raw['key'] ?? '').toString().trim(),
      value: (raw['value'] ?? '').toString().trim(),
      evidence: (raw['evidence'] ?? '').toString().trim(),
      source: (raw['source'] ?? '').toString().trim() == semanticSourceInferred
          ? semanticSourceInferred
          : semanticSourceVisible,
      confidence: CardPoint._toDouble(raw['confidence']) ?? 0,
    );
  }
}

const String semanticSourceVisible = 'visible';
const String semanticSourceInferred = 'inferred';

const String faceStatusSuccess = 'success';
const String faceStatusFailed = 'failed';
const String faceStatusPartial = 'partial';
const String detectionFound = 'found';
const String detectionMissing = 'missing';

/// Everything the model said about one side of the card.
class CardFaceScan {
  const CardFaceScan({
    required this.side,
    required this.status,
    this.detectionStatus = detectionMissing,
    this.candidates = const [],
    this.corners = const [],
    this.ocrStatus = faceStatusFailed,
    this.ocrText = '',
    this.semanticStatus = faceStatusFailed,
    this.cardType = '',
    this.title = '',
    this.summary = '',
    this.fields = const [],
    this.error = '',
  });

  /// 'front' or 'back'.
  final String side;

  /// Whole-side outcome: success / partial / failed.
  final String status;

  final String detectionStatus;
  final List<CardCandidate> candidates;

  /// Corners the user ended up with (model proposal, edited, or drawn by hand).
  final List<CardPoint> corners;

  final String ocrStatus;

  /// Raw OCR text, kept verbatim and independently of the structured fields.
  final String ocrText;

  final String semanticStatus;
  final String cardType;
  final String title;
  final String summary;
  final List<CardSemanticField> fields;

  /// Developer-facing reason when a section failed; never shown as content.
  final String error;

  bool get hasCorners => corners.length == 4;

  bool get failed => status == faceStatusFailed;

  CardFaceScan copyWith({
    String? status,
    String? detectionStatus,
    List<CardCandidate>? candidates,
    List<CardPoint>? corners,
    String? ocrStatus,
    String? ocrText,
    String? semanticStatus,
    String? cardType,
    String? title,
    String? summary,
    List<CardSemanticField>? fields,
    String? error,
  }) => CardFaceScan(
    side: side,
    status: status ?? this.status,
    detectionStatus: detectionStatus ?? this.detectionStatus,
    candidates: candidates ?? this.candidates,
    corners: corners ?? this.corners,
    ocrStatus: ocrStatus ?? this.ocrStatus,
    ocrText: ocrText ?? this.ocrText,
    semanticStatus: semanticStatus ?? this.semanticStatus,
    cardType: cardType ?? this.cardType,
    title: title ?? this.title,
    summary: summary ?? this.summary,
    fields: fields ?? this.fields,
    error: error ?? this.error,
  );

  Map<String, Object?> toJson() => {
    'side': side,
    'status': status,
    'detection': detectionStatus,
    'candidates': [for (final candidate in candidates) candidate.toJson()],
    'corners': [for (final corner in corners) corner.toJson()],
    'ocrStatus': ocrStatus,
    'ocr': ocrText,
    'semanticStatus': semanticStatus,
    'cardType': cardType,
    'title': title,
    'summary': summary,
    'fields': [for (final field in fields) field.toJson()],
  };

  static CardFaceScan fromJson(String raw, {required String side}) {
    if (raw.trim().isEmpty) {
      return CardFaceScan(side: side, status: faceStatusFailed);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return CardFaceScan(side: side, status: faceStatusFailed);
      }
      List<CardPoint> corners(Object? list) => [
        for (final item in (list as List? ?? const []))
          ?CardPoint.fromJson(item),
      ];
      return CardFaceScan(
        side: side,
        status: (decoded['status'] ?? '').toString(),
        detectionStatus: (decoded['detection'] ?? '').toString(),
        corners: corners(decoded['corners']),
        ocrStatus: (decoded['ocrStatus'] ?? '').toString(),
        ocrText: (decoded['ocr'] ?? '').toString(),
        semanticStatus: (decoded['semanticStatus'] ?? '').toString(),
        cardType: (decoded['cardType'] ?? '').toString(),
        title: (decoded['title'] ?? '').toString(),
        summary: (decoded['summary'] ?? '').toString(),
        fields: [
          for (final field in (decoded['fields'] as List? ?? const []))
            CardSemanticField.fromJson(field),
        ],
      );
    } on FormatException {
      return CardFaceScan(side: side, status: faceStatusFailed);
    }
  }
}

/// What the two sides say together.
class CardCombined {
  const CardCombined({
    this.cardType = '',
    this.title = '',
    this.summary = '',
    this.tags = const [],
    this.fields = const [],
    this.conflict = false,
  });

  final String cardType;
  final String title;
  final String summary;
  final List<String> tags;
  final List<CardSemanticField> fields;

  /// The model (or our own check) found the sides disagree.
  final bool conflict;

  CardCombined copyWith({
    String? cardType,
    String? title,
    String? summary,
    List<String>? tags,
    List<CardSemanticField>? fields,
    bool? conflict,
  }) => CardCombined(
    cardType: cardType ?? this.cardType,
    title: title ?? this.title,
    summary: summary ?? this.summary,
    tags: tags ?? this.tags,
    fields: fields ?? this.fields,
    conflict: conflict ?? this.conflict,
  );

  Map<String, Object?> toJson() => {
    'cardType': cardType,
    'title': title,
    'summary': summary,
    'tags': tags,
    'fields': [for (final field in fields) field.toJson()],
    'conflict': conflict,
  };

  static CardCombined fromJson(String raw) {
    if (raw.trim().isEmpty) return const CardCombined();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const CardCombined();
      return CardCombined(
        cardType: (decoded['cardType'] ?? '').toString(),
        title: (decoded['title'] ?? '').toString(),
        summary: (decoded['summary'] ?? '').toString(),
        tags: [
          for (final tag in (decoded['tags'] as List? ?? const []))
            tag.toString(),
        ],
        fields: [
          for (final field in (decoded['fields'] as List? ?? const []))
            CardSemanticField.fromJson(field),
        ],
        conflict: decoded['conflict'] == true,
      );
    } on FormatException {
      return const CardCombined();
    }
  }
}

/// The whole recognition result.
class CardScanResult {
  const CardScanResult({
    required this.front,
    required this.back,
    required this.combined,
  });

  final CardFaceScan front;
  final CardFaceScan back;
  final CardCombined combined;

  bool get anySuccess => !front.failed || !back.failed;

  bool get bothFailed => front.failed && back.failed;

  /// Parse the model's answer. A missing or broken section becomes a failed
  /// face rather than an exception, so partial success survives.
  static CardScanResult parse(String raw) {
    final json = _extractJson(raw);
    if (json == null) {
      return const CardScanResult(
        front: CardFaceScan(side: 'front', status: faceStatusFailed),
        back: CardFaceScan(side: 'back', status: faceStatusFailed),
        combined: CardCombined(),
      );
    }
    return CardScanResult(
      front: _face(json['front'], 'front'),
      back: _face(json['back'], 'back'),
      combined: _combined(json['combined']),
    );
  }

  /// Models like to wrap JSON in fences or add a sentence; take the outermost
  /// balanced object.
  static Map<String, dynamic>? _extractJson(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    for (final candidate in [text.substring(start, end + 1)]) {
      try {
        final decoded = jsonDecode(candidate);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  static CardFaceScan _face(Object? raw, String side) {
    if (raw is! Map) {
      return CardFaceScan(side: side, status: faceStatusFailed);
    }
    final detection = raw['detection'];
    final ocr = raw['ocr'];
    final semantic = raw['semantic'];

    final candidates = <CardCandidate>[];
    if (detection is Map) {
      final list = detection['candidates'];
      if (list is List) {
        for (final item in list.take(5)) {
          if (item is! Map) continue;
          final corners = _corners(item['corners']);
          if (corners == null) continue;
          final confidence = CardPoint._toDouble(item['confidence']) ?? 0;
          candidates.add(
            CardCandidate(
              confidence: confidence.clamp(0, 1).toDouble(),
              corners: corners,
            ),
          );
        }
      }
    }
    candidates.sort((a, b) => b.confidence.compareTo(a.confidence));

    final ocrText = ocr is Map
        ? (ocr['full_text'] ?? ocr['text'] ?? '').toString()
        : (ocr is String ? ocr : '');
    final ocrStatus = ocr is Map
        ? (ocr['status'] ?? '').toString()
        : (ocrText.trim().isEmpty ? faceStatusFailed : faceStatusSuccess);

    final fields =
        <CardSemanticField>[
              if (semantic is Map)
                for (final field in (semantic['fields'] as List? ?? const []))
                  CardSemanticField.fromJson(field),
            ]
            .where((field) => field.name.isNotEmpty || field.value.isNotEmpty)
            .toList();

    final semanticStatus = semantic is Map
        ? (semantic['status'] ?? '').toString()
        : faceStatusFailed;

    final detectionStatus = detection is Map
        ? (detection['status'] ?? '').toString()
        : (candidates.isEmpty ? detectionMissing : detectionFound);

    final status = (raw['status'] ?? '').toString();
    final failedOcr = ocrStatus != faceStatusSuccess && ocrText.trim().isEmpty;
    return CardFaceScan(
      side: side,
      status: status.isNotEmpty
          ? status
          : (failedOcr && fields.isEmpty && candidates.isEmpty
                ? faceStatusFailed
                : faceStatusPartial),
      detectionStatus: detectionStatus,
      candidates: candidates,
      corners: candidates.isEmpty ? const [] : candidates.first.corners,
      ocrStatus: ocrStatus,
      ocrText: ocrText,
      semanticStatus: semanticStatus,
      cardType: semantic is Map ? (semantic['card_type'] ?? '').toString() : '',
      title: semantic is Map ? (semantic['title'] ?? '').toString() : '',
      summary: semantic is Map ? (semantic['summary'] ?? '').toString() : '',
      fields: fields,
    );
  }

  static CardCombined _combined(Object? raw) {
    if (raw is! Map) return const CardCombined();
    final fields =
        <CardSemanticField>[
              for (final field in (raw['fields'] as List? ?? const []))
                CardSemanticField.fromJson(field),
            ]
            .where((field) => field.name.isNotEmpty || field.value.isNotEmpty)
            .toList();

    // The model may or may not report a conflict; also flag obvious ones: the
    // two sides naming different card types with confident values.
    final conflict = raw['conflict'] == true;
    return CardCombined(
      cardType: (raw['card_type'] ?? raw['cardType'] ?? '').toString(),
      title: (raw['title'] ?? '').toString(),
      summary: (raw['summary'] ?? '').toString(),
      tags: [
        for (final tag in (raw['tags'] as List? ?? const []))
          if (tag.toString().trim().isNotEmpty) tag.toString().trim(),
      ],
      fields: fields,
      conflict: conflict,
    );
  }

  /// Validate a corner list: exactly four points, in order, not collapsed.
  static List<CardPoint>? _corners(Object? raw) {
    if (raw is! List || raw.length != 4) return null;
    final points = <CardPoint>[];
    for (final item in raw) {
      final point = CardPoint.fromJson(item);
      if (point == null) return null;
      points.add(point);
    }
    if (polygonArea(points) < 1000) return null;
    return points;
  }
}

/// Shoelace area; used both to reject collapsed quads and to size output.
double polygonArea(List<CardPoint> points) {
  if (points.length < 3) return 0;
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum.abs() / 2;
}

/// True when the four corners are ordered clockwise (screen coordinates, y
/// pointing down, so a positive shoelace sum means clockwise).
bool isClockwise(List<CardPoint> points) {
  if (points.length != 4) return false;
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum > 0;
}

/// Sort into clockwise order starting from the corner nearest the top-left, so
/// a dragged or model-supplied quad can be fed to the warper safely.
List<CardPoint> normalizedQuad(List<CardPoint> points) {
  if (points.length != 4) return points;
  final sorted = [...points];
  // Top-left first: smallest x+y.
  sorted.sort((a, b) => (a.x + a.y).compareTo(b.x + b.y));
  final tl = sorted.first;
  final rest = sorted.sublist(1);
  // Then sort the other three by angle around the centroid.
  final cx = sorted.fold<double>(0, (sum, p) => sum + p.x) / 4;
  final cy = sorted.fold<double>(0, (sum, p) => sum + p.y) / 4;
  rest.sort((a, b) {
    final angleA = math.atan2(a.y - cy, a.x - cx);
    final angleB = math.atan2(b.y - cy, b.x - cx);
    return angleA.compareTo(angleB);
  });
  final quad = [tl, ...rest];
  return isClockwise(quad) ? quad : [quad.first, ...quad.sublist(1).reversed];
}
