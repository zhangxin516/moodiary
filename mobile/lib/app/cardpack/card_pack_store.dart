import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Color;

import 'package:moodiary_mobile/app/cardpack/card_face.dart';
import 'package:moodiary_mobile/app/cardpack/card_templates.dart';
import 'package:moodiary_platform/moodiary_platform.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Stable identity for a card row, used by sync instead of the auto-increment
/// id. Time-ordered prefix keeps it readable in logs; the random tail keeps two
/// devices from ever picking the same one.
String newCardUid() {
  final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final tail = Random.secure().nextInt(1 << 30).toRadixString(36);
  return '$ts$tail';
}

/// The card pack's side of a deletion.
///
/// The store must not import the sync package, so the bridge installs these two
/// callbacks at start-up. Without sync the callbacks stay null and deleting a
/// card is a purely local act, exactly as before.
abstract final class CardPackSyncHooks {
  static Future<void> Function(String uid)? onCardDeleted;
  static Future<void> Function(String uid)? onRecordDeleted;

  static Future<void> cardDeleted(String uid) async {
    final hook = onCardDeleted;
    if (hook == null || uid.isEmpty) return;
    try {
      await hook(uid);
    } catch (_) {
      // A failed tombstone must not break the delete the user asked for.
    }
  }

  static Future<void> recordDeleted(String uid) async {
    final hook = onRecordDeleted;
    if (hook == null || uid.isEmpty) return;
    try {
      await hook(uid);
    } catch (_) {}
  }
}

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
    this.frontOcr = '',
    this.backOcr = '',
    this.frontScan = '',
    this.backScan = '',
    this.combined = '',
    this.displayOrientation = cardOrientAuto,
    this.templateId = '',
    this.backgroundPath = '',
    this.subtitle = '',
    this.issuer = '',
    this.holderName = '',
    this.barcode = '',
    this.faceStyle = cardFaceFull,
    this.inkMode = cardInkAuto,
    this.uid = '',
  });

  final int id;

  /// Sync identity; empty only for a row that has never been through the
  /// migration (the store fills it on open).
  final String uid;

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

  /// What the scanner read, kept apart on purpose: the raw OCR text survives the
  /// user rewriting the structured fields, and each side keeps its own record.
  final String frontOcr;
  final String backOcr;

  /// JSON blobs of [CardFaceScan] for each side, plus the combined result.
  final String frontScan;
  final String backScan;
  final String combined;

  /// How the card is laid out in the grid: [cardOrientAuto] follows the cover's
  /// real pixel shape, the other two pin it. It never touches the stored image.
  final String displayOrientation;

  /// Which built-in face this card was made from ('' for old photo cards).
  final String templateId;

  /// A skin image brought in by the user — an externally generated background,
  /// or their own picture. Drawn under the text layer, cropped to the ratio.
  final String backgroundPath;

  /// Info layer fields the template prints.
  final String subtitle;
  final String issuer;
  final String holderName;
  final String barcode;

  /// How the face is drawn: [cardFaceFull] prints the info layer,
  /// [cardFaceCover] leaves the picture alone.
  final String faceStyle;

  /// Text colour on the face: [cardInkAuto] follows the template, the other two
  /// force light/dark ink for skins whose own contrast cannot be trusted.
  final String inkMode;

  bool get isTemplateCard => templateId.isNotEmpty || backgroundPath.isNotEmpty;

  /// Whether the face prints anything at all. An empty face is fine on the
  /// form (that is how you start), but a blank tile tells the user nothing.
  bool get hasFaceText => [
    title,
    subtitle,
    issuer,
    holderName,
    number,
    barcode,
  ].any((value) => value.trim().isNotEmpty);

  bool get isOrientationPinned => displayOrientation != cardOrientAuto;

  /// The concrete orientation used to draw this card.
  CardOrientation get faceOrientation {
    final template = CardTemplate.byId(templateId);
    if (template != null) return template.orientation;
    return displayOrientation == cardOrientPortrait
        ? CardOrientation.portrait
        : CardOrientation.landscape;
  }

  /// Everything the face renderer needs, straight from the row.
  CardFaceData get face => CardFaceData(
    orientation: faceOrientation,
    templateId: templateId,
    title: title,
    subtitle: subtitle,
    issuer: issuer,
    holderName: holderName,
    number: number,
    expiry: expiryLabel,
    barcode: barcode,
    backgroundPath: backgroundPath,
    showText: faceStyle != cardFaceCover,
    inkOverride: switch (inkMode) {
      cardInkLight => cardInkLightColor,
      cardInkDark => cardInkDarkColor,
      _ => null,
    },
    photoPath: isTemplateCard ? '' : coverPath,
  );

  /// The image the grid shows for an old photo card.
  String get coverPath => frontPath.isNotEmpty ? frontPath : backPath;

  /// The card type the scanner guessed, when it recorded one.
  String get cardType => _combinedMap['cardType']?.toString().trim() ?? '';

  /// The scanned summary, when there is one.
  String get scanSummary => _combinedMap['summary']?.toString().trim() ?? '';

  Map<String, Object?> get _combinedMap {
    if (combined.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(combined);
      if (decoded is Map) return decoded.cast<String, Object?>();
    } on FormatException {
      return const {};
    }
    return const {};
  }

  /// "尾号 1234" — a list-level reading of the number. The full value stays on
  /// the detail page (and in the copy button); the grid only ever shows the tail.
  String get numberTail {
    final digits = number.replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
    if (digits.length < 4) return '';
    return '尾号 ${digits.substring(digits.length - 4)}';
  }

  /// The one-line summary under the title: an institution-ish field first, then
  /// the number tail, then the expiry. Nothing is invented; empty parts drop out.
  String get listSummary {
    final institution = _institution;
    if (institution.isNotEmpty) return institution;
    if (numberTail.isNotEmpty) return numberTail;
    if (expiryLabel.isNotEmpty) return expiryLabel;
    return scanSummary;
  }

  String get _institution {
    const keys = ['机构', '银行', '发卡', '发行', '公司', '品牌', '组织'];
    for (final field in fields) {
      final name = field.name.trim();
      final value = field.value.trim();
      if (name.isEmpty || value.isEmpty) continue;
      if (keys.any(name.contains)) return value;
    }
    return '';
  }

  bool get hasScan =>
      frontOcr.isNotEmpty || backOcr.isNotEmpty || combined.isNotEmpty;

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
    final end = expiryMode == cardExpiryNone ? '' : expiryEnd.trim();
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
    String? frontOcr,
    String? backOcr,
    String? frontScan,
    String? backScan,
    String? combined,
    String? displayOrientation,
    String? templateId,
    String? backgroundPath,
    String? subtitle,
    String? issuer,
    String? holderName,
    String? barcode,
    String? faceStyle,
    String? inkMode,
  }) {
    return CardEntry(
      id: id,
      uid: uid,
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
      frontOcr: frontOcr ?? this.frontOcr,
      backOcr: backOcr ?? this.backOcr,
      frontScan: frontScan ?? this.frontScan,
      backScan: backScan ?? this.backScan,
      combined: combined ?? this.combined,
      displayOrientation: displayOrientation ?? this.displayOrientation,
      templateId: templateId ?? this.templateId,
      backgroundPath: backgroundPath ?? this.backgroundPath,
      subtitle: subtitle ?? this.subtitle,
      issuer: issuer ?? this.issuer,
      holderName: holderName ?? this.holderName,
      barcode: barcode ?? this.barcode,
      faceStyle: faceStyle ?? this.faceStyle,
      inkMode: inkMode ?? this.inkMode,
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

  String get _dir =>
      p.join(PlatformService.get().applicationSupportPath, 'cardpack');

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
        uid TEXT NOT NULL DEFAULT '',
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
        front_ocr TEXT NOT NULL DEFAULT '',
        back_ocr TEXT NOT NULL DEFAULT '',
        front_scan TEXT NOT NULL DEFAULT '',
        back_scan TEXT NOT NULL DEFAULT '',
        combined_json TEXT NOT NULL DEFAULT '',
        display_orientation TEXT NOT NULL DEFAULT 'auto',
        template_id TEXT NOT NULL DEFAULT '',
        background_path TEXT NOT NULL DEFAULT '',
        subtitle TEXT NOT NULL DEFAULT '',
        issuer TEXT NOT NULL DEFAULT '',
        holder_name TEXT NOT NULL DEFAULT '',
        barcode TEXT NOT NULL DEFAULT '',
        face_style TEXT NOT NULL DEFAULT 'full',
        ink_mode TEXT NOT NULL DEFAULT 'auto',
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
    // Sync identity: rows need a stable name that survives re-installs and does
    // not collide with another device's auto-increment id.
    if (!columns.contains('uid')) {
      database.execute(
        "ALTER TABLE records ADD COLUMN uid TEXT NOT NULL DEFAULT ''",
      );
    }
    _backfillUids(database, 'records');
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
      // Card scanning arrived later; these five carry its output and default to
      // empty, so cards made before it keep reading exactly as they did.
      'front_ocr': "TEXT NOT NULL DEFAULT ''",
      'back_ocr': "TEXT NOT NULL DEFAULT ''",
      'front_scan': "TEXT NOT NULL DEFAULT ''",
      'back_scan': "TEXT NOT NULL DEFAULT ''",
      'combined_json': "TEXT NOT NULL DEFAULT ''",
      // Grid layout choice; 'auto' keeps every card made before it unchanged.
      'display_orientation': "TEXT NOT NULL DEFAULT 'auto'",
      // Template faces arrived after the photo cards: a card without any of
      // these keeps rendering exactly as it did (photo + caption).
      'template_id': "TEXT NOT NULL DEFAULT ''",
      'background_path': "TEXT NOT NULL DEFAULT ''",
      'subtitle': "TEXT NOT NULL DEFAULT ''",
      'issuer': "TEXT NOT NULL DEFAULT ''",
      'holder_name': "TEXT NOT NULL DEFAULT ''",
      'barcode': "TEXT NOT NULL DEFAULT ''",
      // Face display: 'full' keeps the info layer, 'cover' shows the picture
      // alone. 'auto' ink follows the template; light/dark force a colour for
      // skins whose contrast cannot be trusted.
      'face_style': "TEXT NOT NULL DEFAULT 'full'",
      'ink_mode': "TEXT NOT NULL DEFAULT 'auto'",
      // Sync identity for cards; backfilled right after the ALTERs.
      'uid': "TEXT NOT NULL DEFAULT ''",
    };
    for (final entry in cardAdditions.entries) {
      if (cardColumns.contains(entry.key)) continue;
      database.execute(
        'ALTER TABLE cards ADD COLUMN ${entry.key} ${entry.value}',
      );
    }
    _backfillUids(database, 'cards');
    _db = database;
    return database;
  }

  /// Gives every row a uid once. Rows made before sync existed get one here, so
  /// two devices never fight over the same auto-increment id.
  static void _backfillUids(Database database, String table) {
    final rows = database.select(
      "SELECT id FROM $table WHERE uid IS NULL OR uid = ''",
    );
    for (final row in rows) {
      database.execute(
        'UPDATE $table SET uid = ? WHERE id = ?',
        [newCardUid(), row['id'] as int],
      );
    }
  }

  /// [sort]: 0 = last modified, 1 = created, 2 = title A-Z.
  List<CardEntry> all({int sort = 0}) {
    final rows = db.select(
      'SELECT * FROM cards ORDER BY ${_cardOrderBy(sort)}',
    );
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
    String frontOcr = '',
    String backOcr = '',
    String frontScan = '',
    String backScan = '',
    String combined = '',
    String displayOrientation = cardOrientAuto,
    String templateId = '',
    String backgroundPath = '',
    String subtitle = '',
    String issuer = '',
    String holderName = '',
    String barcode = '',
    String faceStyle = cardFaceFull,
    String inkMode = cardInkAuto,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO cards (title, number, expiry, expiry_mode, expiry_start, '
      'expiry_end, note, fields, front_path, back_path, front_ocr, back_ocr, '
      'front_scan, back_scan, combined_json, display_orientation, template_id, '
      'background_path, subtitle, issuer, holder_name, barcode, face_style, '
      'ink_mode, uid, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, '
      '?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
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
        frontOcr,
        backOcr,
        frontScan,
        backScan,
        combined,
        displayOrientation,
        templateId,
        backgroundPath,
        subtitle,
        issuer,
        holderName,
        barcode,
        faceStyle,
        inkMode,
        newCardUid(),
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
      'back_path = ?, front_ocr = ?, back_ocr = ?, front_scan = ?, '
      'back_scan = ?, combined_json = ?, display_orientation = ?, '
      'template_id = ?, background_path = ?, subtitle = ?, issuer = ?, '
      'holder_name = ?, barcode = ?, face_style = ?, ink_mode = ?, '
      'updated_at = ? WHERE id = ?',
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
        entry.frontOcr,
        entry.backOcr,
        entry.frontScan,
        entry.backScan,
        entry.combined,
        entry.displayOrientation,
        entry.templateId,
        entry.backgroundPath,
        entry.subtitle,
        entry.issuer,
        entry.holderName,
        entry.barcode,
        entry.faceStyle,
        entry.inkMode,
        DateTime.now().millisecondsSinceEpoch,
        entry.id,
      ],
    );
  }

  /// Deletes the row and the photos/skins it owns. The deletion is announced to
  /// sync first, so the other devices learn about it too.
  Future<void> delete(CardEntry entry) async {
    await CardPackSyncHooks.cardDeleted(entry.uid);
    db.execute('DELETE FROM cards WHERE id = ?', [entry.id]);
    for (final path in [
      entry.frontPath,
      entry.backPath,
      entry.backgroundPath,
    ]) {
      if (path.isEmpty) continue;
      final file = File(path);
      if (file.existsSync()) await file.delete();
    }
  }

  /// Card rows by their sync identity.
  CardEntry? cardByUid(String uid) {
    if (uid.isEmpty) return null;
    final rows = db.select('SELECT * FROM cards WHERE uid = ? LIMIT 1', [uid]);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  /// Applies a row that arrived from another device.
  ///
  /// Insert or update by uid, never by auto-increment id — ids mean nothing
  /// outside the phone that created them.
  void upsertByUid(Map<String, Object?> values) {
    final uid = values['uid'] as String? ?? '';
    if (uid.isEmpty) return;
    final existing = cardByUid(uid);
    // Keep the sender's timestamp: stamping `now` here would make every pulled
    // row look newer than the remote and push it back on the next sync.
    final updatedMs =
        (values['updatedMs'] as int?) ?? DateTime.now().millisecondsSinceEpoch;
    final fields = _fieldValues(values);
    if (existing == null) {
      db.execute(
        'INSERT INTO cards (uid, title, number, expiry, expiry_mode, '
        'expiry_start, expiry_end, note, fields, front_path, back_path, '
        'front_ocr, back_ocr, front_scan, back_scan, combined_json, '
        'display_orientation, template_id, background_path, subtitle, issuer, '
        'holder_name, barcode, face_style, ink_mode, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '
        '?, ?, ?, ?, ?, ?, ?)',
        [uid, ...fields, updatedMs, updatedMs],
      );
    } else {
      db.execute(
        'UPDATE cards SET title = ?, number = ?, expiry = ?, expiry_mode = ?, '
        'expiry_start = ?, expiry_end = ?, note = ?, fields = ?, '
        'front_path = ?, back_path = ?, front_ocr = ?, back_ocr = ?, '
        'front_scan = ?, back_scan = ?, combined_json = ?, '
        'display_orientation = ?, template_id = ?, background_path = ?, '
        'subtitle = ?, issuer = ?, holder_name = ?, barcode = ?, '
        'face_style = ?, ink_mode = ?, updated_at = ? WHERE uid = ?',
        [...fields, updatedMs, uid],
      );
    }
  }

  /// The 24 data columns, in table order, from a synced payload.
  List<Object?> _fieldValues(Map<String, Object?> values) {
    String text(String key) => values[key]?.toString() ?? '';
    return [
      text('title'),
      text('number'),
      text('expiry'),
      text('expiryMode').isEmpty ? cardExpiryNone : text('expiryMode'),
      text('expiryStart'),
      text('expiryEnd'),
      text('note'),
      text('fields').isEmpty ? '[]' : text('fields'),
      text('frontPath'),
      text('backPath'),
      text('frontOcr'),
      text('backOcr'),
      text('frontScan'),
      text('backScan'),
      text('combined'),
      text('displayOrientation').isEmpty
          ? cardOrientAuto
          : text('displayOrientation'),
      text('templateId'),
      text('backgroundPath'),
      text('subtitle'),
      text('issuer'),
      text('holderName'),
      text('barcode'),
      text('faceStyle').isEmpty ? cardFaceFull : text('faceStyle'),
      text('inkMode').isEmpty ? cardInkAuto : text('inkMode'),
    ];
  }

  /// Drops a card that another device deleted.
  void deleteByUid(String uid) {
    if (uid.isEmpty) return;
    db.execute('DELETE FROM cards WHERE uid = ?', [uid]);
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
      uid: row['uid'] as String? ?? '',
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
      frontOcr: row['front_ocr'] as String? ?? '',
      backOcr: row['back_ocr'] as String? ?? '',
      frontScan: row['front_scan'] as String? ?? '',
      backScan: row['back_scan'] as String? ?? '',
      combined: row['combined_json'] as String? ?? '',
      displayOrientation:
          row['display_orientation'] as String? ?? cardOrientAuto,
      templateId: row['template_id'] as String? ?? '',
      backgroundPath: row['background_path'] as String? ?? '',
      subtitle: row['subtitle'] as String? ?? '',
      issuer: row['issuer'] as String? ?? '',
      holderName: row['holder_name'] as String? ?? '',
      barcode: row['barcode'] as String? ?? '',
      faceStyle: row['face_style'] as String? ?? cardFaceFull,
      inkMode: row['ink_mode'] as String? ?? cardInkAuto,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }
}

const String cardExpiryNone = 'none';
const String cardExpiryUntil = 'until';
const String cardExpiryRange = 'range';

/// Grid orientation: follow the cover's real shape, or pin it.
const String cardOrientAuto = 'auto';
const String cardOrientLandscape = 'landscape';
const String cardOrientPortrait = 'portrait';

/// Face display: print the info layer, or leave the picture alone.
const String cardFaceFull = 'full';
const String cardFaceCover = 'cover';

/// Face text colour: follow the template, or force one.
const String cardInkAuto = 'auto';
const String cardInkLight = 'light';
const String cardInkDark = 'dark';

/// Forced ink colours. White reads on almost every picture; the dark one is a
/// near-black rather than pure black so it still looks like card printing.
const Color cardInkLightColor = Color(0xFFFFFFFF);
const Color cardInkDarkColor = Color(0xFF14161A);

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
    this.uid = '',
  });

  final int id;

  /// Sync identity; see [CardEntry.uid].
  final String uid;
  final String title;

  /// Free-form bucket ("账号", "证件"…). Empty means ungrouped.
  final String group;
  final List<CardField> fields;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get summary => fields
      .where((f) => f.value.trim().isNotEmpty)
      .map((f) => f.value)
      .join(' · ');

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
    final rows = db.select(
      'SELECT * FROM records ORDER BY ${_cardOrderBy(sort)}',
    );
    return rows
        .map((row) {
          final raw = row['fields'] as String;
          final decoded = raw.isEmpty ? const [] : jsonDecode(raw);
          return CardRecord(
            id: row['id'] as int,
            uid: row['uid'] as String? ?? '',
            title: row['title'] as String,
            group: row['group_name'] as String,
            fields: [
              for (final item in decoded as List) CardField.fromJson(item),
            ],
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row['created_at'] as int,
            ),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              row['updated_at'] as int,
            ),
          );
        })
        .toList(growable: false);
  }

  void insertRecord({
    required String title,
    required String group,
    required List<CardField> fields,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      'INSERT INTO records (title, group_name, fields, uid, created_at, '
      'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
      [
        title,
        group,
        jsonEncode([for (final f in fields) f.toJson()]),
        newCardUid(),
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

  Future<void> deleteRecord(CardRecord record) async {
    await CardPackSyncHooks.recordDeleted(record.uid);
    db.execute('DELETE FROM records WHERE id = ?', [record.id]);
  }

  /// Record rows by their sync identity.
  CardRecord? recordByUid(String uid) {
    if (uid.isEmpty) return null;
    final rows = db.select(
      'SELECT * FROM records WHERE uid = ? LIMIT 1',
      [uid],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final raw = row['fields'] as String;
    final decoded = raw.isEmpty ? const [] : jsonDecode(raw);
    return CardRecord(
      id: row['id'] as int,
      uid: uid,
      title: row['title'] as String,
      group: row['group_name'] as String,
      fields: [for (final item in decoded as List) CardField.fromJson(item)],
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
    );
  }

  /// Applies a record that arrived from another device.
  void upsertRecordByUid(Map<String, Object?> values) {
    final uid = values['uid']?.toString() ?? '';
    if (uid.isEmpty) return;
    final title = values['title']?.toString() ?? '';
    final group = values['group']?.toString() ?? '';
    final fields = values['fields']?.toString() ?? '[]';
    final updatedMs =
        (values['updatedMs'] as int?) ?? DateTime.now().millisecondsSinceEpoch;
    if (recordByUid(uid) == null) {
      db.execute(
        'INSERT INTO records (uid, title, group_name, fields, created_at, '
        'updated_at) VALUES (?, ?, ?, ?, ?, ?)',
        [uid, title, group, fields, updatedMs, updatedMs],
      );
    } else {
      db.execute(
        'UPDATE records SET title = ?, group_name = ?, fields = ?, '
        'updated_at = ? WHERE uid = ?',
        [title, group, fields, updatedMs, uid],
      );
    }
  }

  /// Drops a record that another device deleted.
  void deleteRecordByUid(String uid) {
    if (uid.isEmpty) return;
    db.execute('DELETE FROM records WHERE uid = ?', [uid]);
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
