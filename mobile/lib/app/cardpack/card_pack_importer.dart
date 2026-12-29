import 'dart:convert';

import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_di/moodiary_di.dart';

import 'card_pack_store.dart';

/// One record the model pulled out of pasted text, before the user confirms it.
class ImportedRecord {
  ImportedRecord({
    required this.title,
    required this.group,
    required this.fields,
    this.selected = true,
  });

  final String title;
  final String group;
  final List<CardField> fields;
  bool selected;
}

class ImportParseException implements Exception {
  const ImportParseException(this.reason);

  /// 'notConfigured' | 'failed'
  final String reason;
}

/// Turns a wall of pasted text into draft records, using the same provider and
/// key the assistant already has configured.
abstract final class CardPackImporter {
  static const _systemPrompt = '''
You extract records from text the user pastes (accounts, IDs, cards, notes).
Reply with ONE JSON object and nothing else:
{"records":[{"title":"","group":"","fields":[{"name":"","value":""}]}]}
Rules:
- One array element per distinct thing being recorded. Split on obvious
  separators (blank lines, numbering, "---", a new title line).
- title: a short human label. If the text names the thing, use that name.
- group: reuse one of the EXISTING GROUPS when it fits, otherwise a short
  bucket such as 账号, 证件, 银行卡, 其他. Use "" when nothing fits.
- fields: every label/value pair you can see, copied exactly as printed —
  never reformat numbers, never invent values, never translate. If the text is
  a plain sentence without labels, put the useful parts under short labels of
  your own (e.g. 内容, 备注).
- Skip anything that is not recordable data.
''';

  /// [existingGroups] is passed to the model so it can reuse a group instead of
  /// inventing a near-duplicate.
  static Future<List<ImportedRecord>> parse(
    String text, {
    required List<String> existingGroups,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];

    final repo = getIt<LlmProviderRepository>();
    final provider = await repo.getActiveProvider();
    if (provider == null) throw const ImportParseException('notConfigured');
    final key = await repo.getKey(provider.id) ?? '';
    if (key.trim().isEmpty) throw const ImportParseException('notConfigured');
    final model = provider.defaultModel.isNotEmpty
        ? provider.defaultModel
        : (provider.models.isEmpty ? '' : provider.models.first);
    if (model.isEmpty) throw const ImportParseException('notConfigured');
    final route = ModelResolver.resolve(provider, model);

    final buffer = StringBuffer();
    final request = AssistantChatRequest(
      type: route.protocol,
      baseUrl: route.baseUrl,
      apiKey: key,
      model: route.modelId,
      systemPrompt: _systemPrompt,
      maxTokens: 2000,
      history: [
        AssistantMessage.user(
          existingGroups.isEmpty
              ? trimmed
              : 'EXISTING GROUPS: ${existingGroups.join(', ')}\n\n'
                    'TEXT:\n$trimmed',
        ),
      ],
      tools: false,
    );

    try {
      await for (final event in getIt<AssistantService>().chat(request)) {
        if (event.kind == AssistantStreamKind.text) buffer.write(event.text);
      }
    } catch (e) {
      throw ImportParseException('failed: $e');
    }
    return _parse(buffer.toString());
  }

  static List<ImportedRecord> _parse(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) throw const ImportParseException('failed');
    final Object? decoded;
    try {
      decoded = jsonDecode(raw.substring(start, end + 1));
    } on FormatException {
      throw const ImportParseException('failed');
    }
    if (decoded is! Map) throw const ImportParseException('failed');
    final list = decoded['records'];
    if (list is! List) return const [];

    return [
          for (final item in list)
            if (item is Map)
              ImportedRecord(
                title: (item['title'] ?? '').toString().trim(),
                group: (item['group'] ?? '').toString().trim(),
                fields: [
                  for (final field in (item['fields'] as List? ?? const []))
                    if (field is Map)
                      CardField(
                        name: (field['name'] ?? '').toString().trim(),
                        value: (field['value'] ?? '').toString().trim(),
                      ),
                ].where((field) => !field.isEmpty).toList(),
              ),
        ]
        .where((record) => record.fields.isNotEmpty || record.title.isNotEmpty)
        .toList();
  }
}
