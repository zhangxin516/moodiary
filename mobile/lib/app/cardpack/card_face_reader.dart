import 'dart:convert';

import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_di/moodiary_di.dart';

/// What a model could read off the photo of a card.
class CardFaceFields {
  const CardFaceFields({
    required this.title,
    required this.number,
    required this.expiry,
    required this.note,
  });

  final String title;
  final String number;
  final String expiry;
  final String note;

  bool get isEmpty =>
      title.isEmpty && number.isEmpty && expiry.isEmpty && note.isEmpty;
}

class CardFaceException implements Exception {
  const CardFaceException(this.reason);

  /// 'notConfigured' when no provider or key is set up, 'failed' otherwise.
  final String reason;
}

/// Asks the user's configured model to read a card photo and hand back fields.
///
/// The model has to accept images (DeepSeek V4.1 Flash and the VL models on the
/// usual gateways do). The request goes through the same provider, key and
/// protocol the assistant uses, so there is nothing extra to configure here —
/// choosing a vision-capable model in settings is the only requirement.
abstract final class CardFaceReader {
  static const _systemPrompt = '''
You read a photo of a card (membership, bank, identity, ticket, gift card).
Reply with ONE JSON object and nothing else:
{"title": "", "number": "", "expiry": "", "note": ""}
Rules:
- Copy the printed text as it appears; do not translate or reformat it.
- title: the card's name or the brand on it.
- number: the main card number, keep the printed spacing and grouping.
- expiry: the expiry or valid-through field as printed; "" when absent.
- note: anything else worth keeping (holder name, tier, terms), one short line.
- Use "" rather than guessing. Never invent digits.
''';

  static Future<CardFaceFields> read(String imagePath) async {
    final repo = getIt<LlmProviderRepository>();
    final provider = await repo.getActiveProvider();
    if (provider == null) {
      throw const CardFaceException('notConfigured');
    }
    final key = await repo.getKey(provider.id) ?? '';
    if (key.trim().isEmpty) {
      throw const CardFaceException('notConfigured');
    }
    final model = provider.defaultModel.isNotEmpty
        ? provider.defaultModel
        : (provider.models.isEmpty ? '' : provider.models.first);
    if (model.isEmpty) {
      throw const CardFaceException('notConfigured');
    }

    final route = ModelResolver.resolve(provider, model);
    final buffer = StringBuffer();
    final request = AssistantChatRequest(
      type: route.protocol,
      baseUrl: route.baseUrl,
      apiKey: key,
      model: route.modelId,
      systemPrompt: _systemPrompt,
      maxTokens: 500,
      history: [
        AssistantMessage.user('Read this card.', imagePath: imagePath),
      ],
      tools: false,
    );

    try {
      await for (final event in getIt<AssistantService>().chat(request)) {
        if (event.kind == AssistantStreamKind.text) buffer.write(event.text);
      }
    } catch (e) {
      throw CardFaceException('failed: $e');
    }

    final fields = _parse(buffer.toString());
    if (fields == null) {
      throw CardFaceException('failed: ${buffer.toString()}');
    }
    return fields;
  }

  static CardFaceFields? _parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    // Models like to wrap JSON in fences or add a sentence before it.
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(text.substring(start, end + 1));
      if (decoded is! Map) return null;
      String pick(String key) {
        final value = decoded[key];
        if (value == null) return '';
        return value.toString().trim();
      }

      return CardFaceFields(
        title: pick('title'),
        number: pick('number'),
        expiry: pick('expiry'),
        note: pick('note'),
      );
    } on FormatException {
      return null;
    }
  }
}
