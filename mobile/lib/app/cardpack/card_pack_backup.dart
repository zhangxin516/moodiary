import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:moodiary_mobile/app/cardpack/card_pack_identity.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:path/path.dart' as p;

/// Rides along in the diary backup: one JSON manifest plus the card photos.
///
/// The archive guards every call into this add-on, so an empty or unreadable
/// card pack simply means "nothing to add" — the diary backup is unaffected
/// either way.
class CardPackBackupAddon implements BackupAddon {
  const CardPackBackupAddon();

  static const jsonPath = 'cardpack/cardpack.json';
  static const photoPrefix = 'cardpack/photo';

  @override
  String get id => 'cardpack';

  @override
  Future<void> exportFiles(ArchiveSink sink) async {
    final store = CardPackStore.instance;
    final cards = store.all();
    final records = store.records();
    if (cards.isEmpty && records.isEmpty) return;

    final payload = <String, Object?>{
      'version': 1,
      'cards': [
        for (final card in cards)
          {
            'title': card.title,
            'number': card.number,
            'expiry': card.expiry,
            'note': card.note,
            'front': card.frontPath.isEmpty ? '' : p.basename(card.frontPath),
            'back': card.backPath.isEmpty ? '' : p.basename(card.backPath),
          },
      ],
      'records': [
        for (final record in records)
          {
            'title': record.title,
            'group': record.group,
            'fields': [
              for (final field in record.fields)
                {'name': field.name, 'value': field.value},
            ],
          },
      ],
    };

    await sink.addBytes(
      jsonPath,
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );

    final seen = <String>{};
    for (final card in cards) {
      for (final path in [card.frontPath, card.backPath]) {
        if (path.isEmpty) continue;
        final name = p.basename(path);
        if (!seen.add(name)) continue;
        final file = File(path);
        if (!file.existsSync()) continue;
        await sink.addLocalFile('$photoPrefix/$name', path);
      }
    }
  }

  static String cardKey(CardEntry card) => cardKeyOf(
    card.title,
    card.number,
    card.expiry,
    card.note,
  );

  static String cardKeyOf(
    String title,
    String number,
    String expiry,
    String note,
  ) => cardIdentity(
    title: title,
    number: number,
    expiry: expiry,
    note: note,
  );

  static String recordKey(CardRecord record) =>
      recordKeyOf(record.title, record.group, record.fields);

  static String recordKeyOf(
    String title,
    String group,
    List<CardField> fields,
  ) => recordIdentity(
    title: title,
    group: group,
    fields: [
      for (final field in fields) (field.name, field.value),
    ],
  );

  @override
  Future<void> restoreFiles(String extractDir) async {
    final manifest = File(p.join(extractDir, 'cardpack', 'cardpack.json'));
    if (!manifest.existsSync()) return;
    final decoded = jsonDecode(await manifest.readAsString());
    if (decoded is! Map<String, dynamic>) return;

    final store = CardPackStore.instance;
    var seq = 0;
    // Restoring the same backup twice must not double the pack, so every entry
    // is matched against what is already there by content, not by id.
    final knownCards = {
      for (final card in store.all()) cardKey(card),
    };
    final knownRecords = {
      for (final record in store.records()) recordKey(record),
    };

    String copyPhoto(Object? raw) {
      final name = raw?.toString() ?? '';
      if (name.isEmpty) return '';
      final source = File(p.join(extractDir, 'cardpack', 'photo', name));
      if (!source.existsSync()) return '';
      final target = File(
        p.join(store.photoDir, 'restored-${DateTime.now().microsecondsSinceEpoch}-${seq++}-$name'),
      );
      target.writeAsBytesSync(source.readAsBytesSync());
      return target.path;
    }

    for (final raw in (decoded['cards'] as List<Object?>? ?? const [])) {
      if (raw is! Map) continue;
      final title = (raw['title'] ?? '').toString();
      final number = (raw['number'] ?? '').toString();
      final expiry = (raw['expiry'] ?? '').toString();
      final note = (raw['note'] ?? '').toString();
      final key = cardKeyOf(title, number, expiry, note);
      if (!knownCards.add(key)) continue;
      store.insert(
        title: title,
        number: number,
        expiry: expiry,
        note: note,
        frontPath: copyPhoto(raw['front']),
        backPath: copyPhoto(raw['back']),
      );
    }

    for (final raw in (decoded['records'] as List<Object?>? ?? const [])) {
      if (raw is! Map) continue;
      final fields = <CardField>[];
      for (final field in (raw['fields'] as List<Object?>? ?? const [])) {
        if (field is! Map) continue;
        fields.add(
          CardField(
            name: (field['name'] ?? '').toString(),
            value: (field['value'] ?? '').toString(),
          ),
        );
      }
      final title = (raw['title'] ?? '').toString();
      final group = (raw['group'] ?? '').toString();
      final key = recordKeyOf(title, group, fields);
      if (!knownRecords.add(key)) continue;
      store.insertRecord(title: title, group: group, fields: fields);
    }
  }
}
