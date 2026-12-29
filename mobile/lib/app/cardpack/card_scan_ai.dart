import 'dart:async';
import 'dart:convert';

import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_di/moodiary_di.dart';

import 'card_scan_models.dart';

/// Something went wrong around the model.
///
/// [reason] stays short and machine-readable ('notConfigured' / 'failed' /
/// 'noCorners'); [detail] carries what the user can act on — the provider's own
/// message when there is one.
class CardScanException implements Exception {
  const CardScanException(this.reason, [this.detail = '']);

  final String reason;
  final String detail;

  @override
  String toString() => detail.isEmpty ? reason : '$reason: $detail';
}

/// The two AI jobs on a card photo, kept apart on purpose:
///
/// * [detectCorners] — find the card's four corners so the app can straighten
///   the picture locally.
/// * [extract] — read the text and the structured fields (OCR + semantic).
///
/// Both go through the user's configured assistant provider: same repository,
/// same resolver, same protocol. Nothing here adds a key, a model name or a
/// second code path.
abstract final class CardScanAi {
  // ── 1. edges ──────────────────────────────────────────────────────────────

  static const String _cornerPrompt = '''
You find the outer border of a card in a photo.

Reply with ONE JSON object, nothing else:
{"status":"found"|"missing","candidates":[{"confidence":0.0-1.0,"corners":[{"x":0,"y":0},{"x":0,"y":0},{"x":0,"y":0},{"x":0,"y":0}]}]}

Rules:
- Coordinates are normalized to 0..1000 over the FULL photo, x to the right, y down.
- Four corners, clockwise, starting at the visually top-left corner.
- Up to 3 candidates, best first, with a confidence each.
- Rotation, tilt, perspective, rounded corners and busy backgrounds are expected.
- When you cannot see the border, reply {"status":"missing","candidates":[]}. Never guess.
''';

  /// Corners for one photo, in normalized 0..1000 coordinates.
  ///
  /// Throws [CardScanException] with reason 'noCorners' when the model reports
  /// that it sees no 边界, and 'failed' when the request itself broke.
  static Future<List<CardPoint>> detectCorners(String path) async {
    final request = await _request(_cornerPrompt, [
      AssistantMessage.user(
        'Find the card border in this photo.',
        imagePath: path,
      ),
    ]);
    final raw = await _collect(request);
    final corners = _parseCorners(raw);
    if (corners == null) {
      throw CardScanException('noCorners', _shorten(raw));
    }
    return corners;
  }

  static List<CardPoint>? _parseCorners(String raw) {
    final json = _extractJson(raw);
    if (json == null) return null;
    final status = (json['status'] ?? '').toString();
    final list = json['candidates'];
    if (list is! List) return null;
    final candidates = <(double, List<CardPoint>)>[];
    for (final item in list.take(3)) {
      if (item is! Map) continue;
      final rawCorners = item['corners'];
      if (rawCorners is! List || rawCorners.length != 4) continue;
      final quad = <CardPoint>[];
      for (final point in rawCorners) {
        final parsed = CardPoint.fromJson(point);
        if (parsed == null) {
          quad.clear();
          break;
        }
        quad.add(parsed);
      }
      if (quad.length != 4 || polygonArea(quad) < 2000) continue;
      final confidence =
          double.tryParse('${item['confidence'] ?? 0}')?.clamp(0, 1) ?? 0.0;
      candidates.add((confidence.toDouble(), normalizedQuad(quad)));
    }
    if (candidates.isEmpty) return null;
    if (status == detectionMissing) return null;
    candidates.sort((a, b) => b.$1.compareTo(a.$1));
    return candidates.first.$2;
  }

  // ── 2. text and fields ────────────────────────────────────────────────────

  static const String _extractPrompt = '''
You read a card from photos (front, and the back when one is attached).

Reply with ONE JSON object, nothing else:
{
  "status": "success" | "partial" | "failed",
  "front": {
    "status": "success" | "partial" | "failed",
    "ocr": {"status": "success" | "partial" | "failed", "full_text": "raw text, keep line breaks"},
    "semantic": {
      "status": "success" | "partial" | "failed",
      "card_type": "", "title": "", "summary": "",
      "fields": [
        {"key": "", "value": "", "evidence": "", "source": "visible" | "inferred", "confidence": 0.0-1.0}
      ]
    }
  },
  "back": { same shape as front },
  "combined": {
    "card_type": "", "title": "", "summary": "", "tags": [""],
    "fields": [ {"key": "", "value": "", "evidence": "", "source": "visible" | "inferred", "confidence": 0.0-1.0} ],
    "conflict": false
  }
}

Text rules:
- Copy what is printed. Keep numbers, IDs, dates, symbols and line breaks.
- Do not translate, do not reformat, do not complete anything hidden or cut off.
- Mark unclear characters with "?" instead of inventing them.
- If both images are the same picture, treat them as one side and say nothing about it.

Field rules:
- Field names are dynamic; the card may be a collectible, a photo card, a paper ticket, an ID…
- source "visible": the value appears on the image. source "inferred": you reasoned it out — say why in evidence.
- Never invent values; use "" when unknown.
- summary: one sentence about what the card IS (issuer, type, purpose). Never describe the photos, the request or the model itself.
- If front and back disagree, keep both, set combined.conflict true and explain in combined.summary.
''';

  /// OCR + structured fields. [backPath] is optional: a one-sided card is the
  /// normal case when the user only shot the front.
  static Future<CardScanResult> extract({
    required String frontPath,
    String? backPath,
  }) async {
    final history = <AssistantMessage>[
      AssistantMessage.user(
        'This is the FRONT side of the card.',
        imagePath: frontPath,
      ),
    ];
    if (backPath != null && backPath.isNotEmpty) {
      history.add(
        AssistantMessage.user(
          'This is the BACK side of the same card.',
          imagePath: backPath,
        ),
      );
    }
    final raw = await _collect(await _request(_extractPrompt, history));
    final result = CardScanResult.parse(raw);
    if (result.front.failed &&
        result.front.ocrText.trim().isEmpty &&
        result.front.fields.isEmpty) {
      throw CardScanException('failed', _shorten(raw));
    }
    return result;
  }

  // ── plumbing ──────────────────────────────────────────────────────────────

  /// Builds a one-shot request against the active provider, or throws
  /// 'notConfigured' with a hint when nothing is set up.
  static Future<AssistantChatRequest> _request(
    String systemPrompt,
    List<AssistantMessage> history,
  ) async {
    final repo = getIt<LlmProviderRepository>();
    final provider = await repo.getActiveProvider();
    if (provider == null) throw const CardScanException('notConfigured');
    final key = await repo.getKey(provider.id) ?? '';
    if (key.trim().isEmpty) throw const CardScanException('notConfigured');
    final model = provider.defaultModel.isNotEmpty
        ? provider.defaultModel
        : (provider.models.isEmpty ? '' : provider.models.first);
    if (model.isEmpty) throw const CardScanException('notConfigured');
    final route = ModelResolver.resolve(provider, model);
    return AssistantChatRequest(
      type: route.protocol,
      baseUrl: route.baseUrl,
      apiKey: key,
      model: route.modelId,
      systemPrompt: systemPrompt,
      maxTokens: 3000,
      history: history,
      tools: false,
    );
  }

  static Future<String> _collect(AssistantChatRequest request) async {
    final buffer = StringBuffer();
    try {
      await for (final event in getIt<AssistantService>().chat(request)) {
        if (event.kind == AssistantStreamKind.text) buffer.write(event.text);
      }
    } catch (e) {
      // The provider's own words are the most useful thing we can show, so they
      // travel with the exception instead of being swallowed.
      throw CardScanException('failed', e.toString());
    }
    final text = buffer.toString();
    if (text.trim().isEmpty) throw const CardScanException('failed', 'empty');
    return text;
  }

  /// Models like to wrap JSON in fences or add a sentence; take the outermost
  /// balanced object.
  static Map<String, dynamic>? _extractJson(String raw) {
    final text = raw.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(text.substring(start, end + 1));
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } on FormatException {
      return null;
    }
    return null;
  }

  static String _shorten(String raw) {
    final text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    return text.length <= 180 ? text : '${text.substring(0, 180)}…';
  }
}
