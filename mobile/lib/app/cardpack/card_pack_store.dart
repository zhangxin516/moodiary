import 'dart:convert';
import 'dart:io';

import 'package:moodiary_platform/moodiary_platform.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// One collected card: a photo of something you carry, or the fields typed in
/// by hand when there is no photo.
/// One collected card: a photo of something you carry, or the fields typed in
/// by hand when there is no photo.
class CardEntry {
  const CardEntry({
    required this.id,
    required this.title,
    required this.number,
    required this.expiry,
    required this.expiryMode,
    required this.expiryStart,
    required this.expiryEnd,
    required this.note,
    required this.fields,
    required this.frontPath,
    required this.backPath,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String title;
  final String number;

  /// Legacy free-text expiry, kept so cards made before the date pickers still
  /// show something sensible.
  final String expiry;

  /// [cardExpiryNone] / [cardExpiryUntil] / [cardExpiryRange].
  final String expiryMode;

  /// ISO dates (yyyy-MM-dd); used when [expiryMode] is not none.
  final String expiryStart;
  final String expiryEnd;

  final String note;

  /// Extra fields on top of the fixed ones — cards differ, so the fixed set is
  /// only a starting point.
  final List<CardField> fields;

  final String frontPath;
  final String backPath;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get hasNumber => number.trim().isNotEmpty;

  bool get hasPhoto => frontPath.isNotEmpty || backPath.isNotEmpty;

  /// What to show for the expiry: structured dates when set, else legacy text.
  String get expiryLabel {
    switch (expiryMode) {
      case cardExpiryUntil:
        return expiryEnd.trim().isEmpty ? '' : '至 ${expiryEnd.trim()}';
      case cardExpiryRange:
        final start = expiryStart.trim();
        final end = expiryEnd.trim();
        if (start.isEmpty && end.isEmpty) return '';
        if (start.isEmpty) return '至 $end';
        if (end.isEmpty) return '$start 起';
        return '$start – $end';
      default:
        return expiry.trim();
    }
  }

  /// True when the printed card has already run out.
  bool get isExpired {
    final end = expiryMode == cardExpiryNone
        ? ''
        : expiryEnd.trim();
    if (end.isEmpty) return false;
    final parsed = DateTime.tryParse(end);
    if (parsed == null) return false;
    return parsed.isBefore(DateTime.now());
  }

  CardEntry copyWith({
    String? title,
    String? number,
    String? expiry,
    String? expiryMode,
    String? expiryStart,
    String? expiryEnd,
    String? note,
    List<CardField>? fields,
    String? frontPath,
    String? backPath,
  }) {
    return CardEntry(
      id: id,
      title: title ?? this.title,
      number: number ?? this.number,
      expiry: expiry ?? this.expiry,
      expiryMode: expiryMode ?? this.expiryMode,
      expiryStart: expiryStart ?? this.expiryStart,
      expiryEnd: expiryEnd ?? this.expiryEnd,
      note: note ?? this.note,
      fields: fields ?? this.fields,
      frontPath: frontPath ?? this.frontPath,
      backPath: backPath ?? this.backPath,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }
}

/// The card pack keeps its own database: it is an independent collection, and
/// a separate file means nothing here can ever disturb the diary schema or its
/// migrations.
class CardPackStore {
  CardPackStore._();

  static final CardPackStore instance = CardPackStore._();

  Database? _db;

  String get _dir => p.join(
    PlatformService.get().applicationSupportPath,
    'cardpack',
  );

  String get photoDir => p.join(_dir, 'photo');

  Database get db {
    final open = _db;
    if (open != null) return open;

    Directory(_dir).createSync(recursive: true);
    Directory(photoDir).createSync(recursive: true);

    final database = sqlite3.open(p.join(_dir, 'cardpack.db'));
    database.execute('''
      CREATE TABLE IF NOT EXISTS records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL DEFAULT '',
        group_name TEXT NOT NULL DEFAULT '',
        fields TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    database.execute('''
      CREATE TABLE IF NOT EXISTS cards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL DEFAULT '',
        number TEXT NOT NULL DEFAULT '',
        expiry TEXT NOT NULL DEFAULT '',
        expiry_mode TEXT NOT NULL DEFAULT 'none',
        expiry_start TEXT NOT NULL DEFAULT '',
        expiry_end TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        fields TEXT NOT NULL DEFAULT '[]',
        front_path TEXT NOT NULL DEFAULT '',
        back_path TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    // Databases created before records had groups get the column added here.
    final columns = database
        .select('PRAGMA table_info(records)')
        .map((row) => row['name'] as String)
        .toSet();
    if (!columns.contains('group_name')) {
      database.execute(
        "ALTER TABLE records ADD COLUMN group_name TEXT NOT NULL DEFAULT ''",
      );
    }
    // Same for cards: expiry modes and custom fields arrived later.
    final cardColumns = database
        .select('PRAGMA table_info(cards)')
        .map((row) => row['name'] as String)
        .toSet();
    const cardAdditions = {
      'expiry_mode': "TEXT NOT NULL DEFAULT 'none'",
      'expiry_start': "TEXT NOT NULL DEFAULT ''",
      'expiry_end': "TEXT NOT NULL DEFAULT ''",
      'fields': "TEXT NOT NULL DEFAULT '[]'",
    };
    for (final entry in cardAdditions.entries) {
      if (cardColumns.contains(entry.key)) continue;
      database.execute(
        'ALTER TABLE cards ADD COLUMN ${entry.key} ${entry.value}',
      );
    }
    _db = database;
    return database;
  }

  /// [sort]: 0 = last modified, 1 = created, 2 = title A-Z.
  List<CardEntry> all({int sort = 0}) {
    final rows = db.select('SELECT * FROM cards ORDER BY ${_cardOrderBy(sort)}');
    return rows.map(_fromRow).toList(growable: false);
  }

  CardEntry insert({
    required String title,
    required String number,
    String expiry = '',
    String expiryMode = cardExpiryNone,
    String expiryStart = '',
    String expiryEnd = '',
    required String note,
    List<CardField> fields = const [],
    required String frontPath,
    required String backPath,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO cards (title, number, expiry, expiry_mode, expiry_start, '
      'expiry_end, note, fields, front_path, back_path, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        title,
        number,
        expiry,
        expiryMode,
        expiryStart,
        expiryEnd,
        note,
        jsonEncode([for (final field in fields) field.toJson()]),
        frontPath,
        backPath,
        now,
        now,
      ],
    );
    return _fromRow(
      db.select('SELECT * FROM cards WHERE id = ?', [db.lastInsertRowId]).first,
    );
  }

  void update(CardEntry entry) {
    db.execute(
      'UPDATE cards SET title = ?, number = ?, expiry = ?, expiry_mode = ?, '
      'expiry_start = ?, expiry_end = ?, note = ?, fields = ?, front_path = ?, '
      'back_path = ?, updated_at = ? WHERE id = ?',
      [
        entry.title,
        entry.number,
        entry.expiry,
        entry.expiryMode,
        entry.expiryStart,
        entry.expiryEnd,
        entry.note,
        jsonEncode([for (final field in entry.fields) field.toJson()]),
        entry.frontPath,
        entry.backPath,
        DateTime.now().millisecondsSinceEpoch,
        entry.id,
      ],
    );
  }

  /// Deletes the row and the photos it owns.
  Future<void> delete(CardEntry entry) async {
    db.execute('DELETE FROM cards WHERE id = ?', [entry.id]);
    for (final path in [entry.frontPath, entry.backPath]) {
      if (path.isEmpty) continue;
      final file = File(path);
      if (file.existsSync()) await file.delete();
    }
  }

  /// Copies a freshly picked image next to the database and returns its path.
  Future<String> importPhoto(List<int> bytes, {required String suffix}) async {
    final file = File(
      p.join(photoDir, '${DateTime.now().microsecondsSinceEpoch}-$suffix.jpg'),
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  CardEntry _fromRow(Row row) {
    final rawFields = row['fields'] as String? ?? '[]';
    var fields = const <CardField>[];
    try {
      final decoded = jsonDecode(rawFields);
      if (decoded is List) {
        fields = [for (final item in decoded) CardField.fromJson(item)];
      }
    } on FormatException {
      fields = const [];
    }
    return CardEntry(
      id: row['id'] as int,
      title: row['title'] as String,
      number: row['number'] as String,
      expiry: row['expiry'] as String,
      expiryMode: row['expiry_mode'] as String? ?? cardExpiryNone,
      expiryStart: row['expiry_start'] as String? ?? '',
      expiryEnd: row['expiry_end'] as String? ?? '',
      note: row['note'] as String,
      fields: fields,
      frontPath: row['front_path'] as String,
      backPath: row['back_path'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }
}

const String cardExpiryNone = 'none';
const String cardExpiryUntil = 'until';
const String cardExpiryRange = 'range';

/// One line of a record: a label and its value, free-form on purpose.
class CardField {
  const CardField({required this.name, required this.value});

  final String name;
  final String value;

  bool get isEmpty => name.trim().isEmpty && value.trim().isEmpty;

  Map<String, String> toJson() => {'name': name, 'value': value};

  static CardField fromJson(Object? raw) {
    if (raw is! Map) return const CardField(name: '', value: '');
    return CardField(
      name: (raw['name'] ?? '').toString(),
      value: (raw['value'] ?? '').toString(),
    );
  }
}

/// The other half of the pack: things that are not cards — an ID number, an
/// account, a Wi-Fi password — kept as labelled fields instead of a photo.
class CardRecord {
  const CardRecord({
    required this.id,
    required this.title,
    required this.group,
    required this.fields,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String title;

  /// Free-form bucket ("账号", "证件"…). Empty means ungrouped.
  final String group;
  final List<CardField> fields;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get summary =>
      fields.where((f) => f.value.trim().isNotEmpty).map((f) => f.value).join(' · ');

  CardRecord copyWith({String? title, String? group, List<CardField>? fields}) {
    return CardRecord(
      id: id,
      title: title ?? this.title,
      group: group ?? this.group,
      fields: fields ?? this.fields,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }
}

extension CardRecordStore on CardPackStore {
  /// [sort]: 0 = last modified, 1 = created, 2 = title A-Z.
  List<CardRecord> records({int sort = 0}) {
    final rows = db.select('SELECT * FROM records ORDER BY ${_cardOrderBy(sort)}');
    return rows.map((row) {
      final raw = row['fields'] as String;
      final decoded = raw.isEmpty ? const [] : jsonDecode(raw);
      return CardRecord(
        id: row['id'] as int,
        title: row['title'] as String,
        group: row['group_name'] as String,
        fields: [
          for (final item in decoded as List) CardField.fromJson(item),
        ],
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
      );
    }).toList(growable: false);
  }

  void insertRecord({
    required String title,
    required String group,
    required List<CardField> fields,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO records (title, group_name, fields, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [
        title,
        group,
        jsonEncode([for (final f in fields) f.toJson()]),
        now,
        now,
      ],
    );
  }

  void updateRecord(CardRecord record) {
    db.execute(
      'UPDATE records SET title = ?, group_name = ?, fields = ?, '
      'updated_at = ? WHERE id = ?',
      [
        record.title,
        record.group,
        jsonEncode([for (final f in record.fields) f.toJson()]),
        DateTime.now().millisecondsSinceEpoch,
        record.id,
      ],
    );
  }

  void deleteRecord(CardRecord record) {
    db.execute('DELETE FROM records WHERE id = ?', [record.id]);
  }

  /// Distinct groups in use, in alphabetical order.

  List<String> recordGroups() {
    final rows = db.select(
      "SELECT DISTINCT group_name FROM records "
      "WHERE group_name <> '' ORDER BY group_name COLLATE NOCASE",
    );
    return [for (final row in rows) row['group_name'] as String];
  }
}
extension CardPackSearch on CardPackStore {
  static String _like(String query) => '%${query.trim()}%';

  /// Cards matching a query in title, number, expiry or note.
  List<CardEntry> searchCards(String query) {
    if (query.trim().isEmpty) return const [];
    final rows = db.select(
      "SELECT * FROM cards WHERE title LIKE ?1 OR number LIKE ?1 "
      "OR expiry LIKE ?1 OR note LIKE ?1 "
      "ORDER BY updated_at DESC LIMIT 20",
      [_like(query)],
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  /// Records matching a query in title, group or any field value.
  List<CardRecord> searchRecords(String query) {
    if (query.trim().isEmpty) return const [];
    final rows = db.select(
      "SELECT * FROM records WHERE title LIKE ?1 OR group_name LIKE ?1 "
      "OR fields LIKE ?1 ORDER BY updated_at DESC LIMIT 20",
      [_like(query)],
    );
    return [
      for (final row in rows)
        CardRecord(
          id: row['id'] as int,
          title: row['title'] as String,
          group: row['group_name'] as String,
          fields: [
            for (final item in jsonDecode(row['fields'] as String) as List)
              CardField.fromJson(item),
          ],
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at'] as int,
          ),
        ),
    ];
  }
}
/// Shared ORDER BY for cards and records. 0 = last modified, 1 = created,
/// 2 = title A-Z.
String _cardOrderBy(int sort) => switch (sort) {
  1 => 'created_at DESC, id DESC',
  2 => 'title COLLATE NOCASE ASC, id ASC',
  _ => 'updated_at DESC, id DESC',
};