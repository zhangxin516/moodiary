import 'dart:convert';

import 'package:moodiary_assistant/moodiary_assistant.dart' show CardPackBridge;
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';

/// Lets the assistant read and write the card pack. Registered at startup; the
/// tools call it and only see plain text/JSON, so the schema stays in one place.
class CardPackBridgeImpl implements CardPackBridge {
  const CardPackBridgeImpl();

  CardPackStore get _store => CardPackStore.instance;

  @override
  String search(String query, {String type = 'all', int limit = 20}) {
    final q = query.trim().toLowerCase();
    bool matches(Iterable<String> values) =>
        q.isEmpty || values.any((v) => v.toLowerCase().contains(q));

    final rows = <String>[];
    if (type != 'record') {
      for (final card in _store.all()) {
        if (rows.length >= limit) break;
        if (!matches([
          card.title,
          card.number,
          card.note,
          card.expiryLabel,
          for (final field in card.fields) '${field.name} ${field.value}',
        ])) {
          continue;
        }
        rows.add(
          'card#${card.id} | ${card.title}'
          '${card.number.isEmpty ? '' : ' | ${card.number}'}'
          '${card.expiryLabel.isEmpty ? '' : ' | ${card.expiryLabel}'}'
          '${card.fields.isEmpty ? '' : ' | +${card.fields.length} fields'}',
        );
      }
    }
    if (type != 'card') {
      for (final record in _store.records()) {
        if (rows.length >= limit) break;
        if (!matches([
          record.title,
          record.group,
          for (final field in record.fields) '${field.name} ${field.value}',
        ])) {
          continue;
        }
        rows.add(
          'record#${record.id} | ${record.title}'
          '${record.group.isEmpty ? '' : ' | group=${record.group}'}'
          ' | ${record.fields.map((f) => '${f.name}=${f.value}').join('; ')}',
        );
      }
    }
    return rows.join('\n');
  }

  @override
  String? detail(String type, int id) {
    if (type == 'card') {
      for (final card in _store.all()) {
        if (card.id != id) continue;
        return jsonEncode({
          'type': 'card',
          'id': card.id,
          'title': card.title,
          'number': card.number,
          'expiry_mode': card.expiryMode,
          'expiry_start': card.expiryStart,
          'expiry_end': card.expiryEnd,
          'expiry_label': card.expiryLabel,
          'expired': card.isExpired,
          'note': card.note,
          'extra_fields': [
            for (final field in card.fields)
              {'name': field.name, 'value': field.value},
          ],
          'has_photo': card.hasPhoto,
        });
      }
      return null;
    }
    for (final record in _store.records()) {
      if (record.id != id) continue;
      return jsonEncode({
        'type': 'record',
        'id': record.id,
        'title': record.title,
        'group': record.group,
        'fields': [
          for (final field in record.fields)
            {'name': field.name, 'value': field.value},
        ],
      });
    }
    return null;
  }

  @override
  List<String> groups() => _store.recordGroups();

  @override
  String write(Map<String, dynamic> input) {
    final action = (input['action'] ?? '').toString();
    final type = (input['type'] ?? '').toString();
    final id = (input['id'] as num?)?.toInt();
    try {
      return type == 'card'
          ? _writeCard(action, id, input)
          : _writeRecord(action, id, input);
    } catch (error) {
      return 'Failed: $error';
    }
  }

  String _writeCard(String action, int? id, Map<String, dynamic> input) {
    final fields = _fieldsFrom(input['extra_fields']);
    switch (action) {
      case 'create':
        final card = _store.insert(
          title: _text(input['title']),
          number: _text(input['number']),
          expiryMode: _expiryMode(input['expiry_mode']),
          expiryStart: _text(input['expiry_start']),
          expiryEnd: _text(input['expiry_end']),
          note: _text(input['note']),
          fields: fields,
          frontPath: '',
          backPath: '',
        );
        return 'Created card#${card.id} "${card.title}".';
      case 'update':
        final current = _cardById(id);
        if (current == null) return 'Failed: no card with id $id.';
        _store.update(
          current.copyWith(
            title: _has(input, 'title') ? _text(input['title']) : null,
            number: _has(input, 'number') ? _text(input['number']) : null,
            expiryMode: _has(input, 'expiry_mode')
                ? _expiryMode(input['expiry_mode'])
                : null,
            expiryStart: _has(input, 'expiry_start')
                ? _text(input['expiry_start'])
                : null,
            expiryEnd: _has(input, 'expiry_end')
                ? _text(input['expiry_end'])
                : null,
            note: _has(input, 'note') ? _text(input['note']) : null,
            fields: _has(input, 'extra_fields') ? fields : null,
          ),
        );
        return 'Updated card#$id.';
      case 'delete':
        final current = _cardById(id);
        if (current == null) return 'Failed: no card with id $id.';
        _store.delete(current);
        return 'Deleted card#$id.';
      default:
        return 'Failed: unknown action "$action".';
    }
  }

  String _writeRecord(String action, int? id, Map<String, dynamic> input) {
    final fields = _fieldsFrom(input['fields']);
    switch (action) {
      case 'create':
        if (fields.isEmpty) {
          return 'Failed: a record needs at least one field with a value.';
        }
        _store.insertRecord(
          title: _text(input['title']),
          group: _text(input['group']),
          fields: fields,
        );
        final created = _store.records().first;
        return 'Created record#${created.id} "${created.title}".';
      case 'update':
        final current = _recordById(id);
        if (current == null) return 'Failed: no record with id $id.';
        _store.updateRecord(
          current.copyWith(
            title: _has(input, 'title') ? _text(input['title']) : null,
            group: _has(input, 'group') ? _text(input['group']) : null,
            fields: _has(input, 'fields') ? fields : null,
          ),
        );
        return 'Updated record#$id.';
      case 'delete':
        final current = _recordById(id);
        if (current == null) return 'Failed: no record with id $id.';
        _store.deleteRecord(current);
        return 'Deleted record#$id.';
      default:
        return 'Failed: unknown action "$action".';
    }
  }

  CardEntry? _cardById(int? id) {
    if (id == null) return null;
    for (final card in _store.all()) {
      if (card.id == id) return card;
    }
    return null;
  }

  CardRecord? _recordById(int? id) {
    if (id == null) return null;
    for (final record in _store.records()) {
      if (record.id == id) return record;
    }
    return null;
  }

  static List<CardField> _fieldsFrom(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          CardField(
            name: (item['name'] ?? '').toString().trim(),
            value: (item['value'] ?? '').toString().trim(),
          ),
    ].where((field) => !field.isEmpty).toList();
  }

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static bool _has(Map<String, dynamic> input, String key) =>
      input.containsKey(key) && input[key] != null;

  static String _expiryMode(Object? raw) {
    final mode = (raw ?? '').toString().trim();
    return const [
          cardExpiryNone,
          cardExpiryUntil,
          cardExpiryRange,
        ].contains(mode)
        ? mode
        : cardExpiryNone;
  }
}
