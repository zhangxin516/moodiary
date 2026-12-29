import 'dart:io';
import 'dart:typed_data';

import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:path/path.dart' as p;

/// Wires the card pack into the sync engine.
///
/// The engine knows nothing about cards: it asks this bridge for rows, hands
/// back rows that arrived from another device, and moves image bytes by content
/// hash. Everything card-shaped stays on this side of the line.
class CardPackSyncImpl implements CardPackSyncBridge {
  CardPackSyncImpl._();

  static final CardPackSyncImpl instance = CardPackSyncImpl._();

  CardPackStore get _store => CardPackStore.instance;

  /// Installs the bridge and the delete hooks. Called once from `main`.
  void install() {
    CardPackSyncBridge.instance = this;
    CardPackSyncHooks.onCardDeleted = (uid) =>
        _recordDeletion(CardSyncItem.cardKey(uid));
    CardPackSyncHooks.onRecordDeleted = (uid) =>
        _recordDeletion(CardSyncItem.recordKey(uid));
  }

  // ── export ────────────────────────────────────────────────────────────────

  @override
  Future<List<CardSyncItem>> exportCards() async {
    final items = <CardSyncItem>[];
    for (final card in _store.all()) {
      final blobs = <String, String>{};
      void put(String slot, String path) {
        final hash = _hashOfPath(path);
        if (hash == null || hash.isEmpty) return;
        blobs[slot] = hash;
        // The engine uploads through `readBlob`, whose storage is the content
        // addressed copy — the original file has a device-specific name, so it
        // is copied here once per hash.
        _ensureBlobFile(path, hash);
      }

      put('front', card.frontPath);
      put('back', card.backPath);
      put('skin', card.backgroundPath);
      items.add(
        CardSyncItem(
          key: CardSyncItem.cardKey(card.uid),
          updatedMs: card.updatedAt.millisecondsSinceEpoch,
          payload: {
            'uid': card.uid,
            'title': card.title,
            'number': card.number,
            'expiry': card.expiry,
            'expiryMode': card.expiryMode,
            'expiryStart': card.expiryStart,
            'expiryEnd': card.expiryEnd,
            'note': card.note,
            'fields': _fieldsJson(card.fields),
            'frontOcr': card.frontOcr,
            'backOcr': card.backOcr,
            'frontScan': card.frontScan,
            'backScan': card.backScan,
            'combined': card.combined,
            'displayOrientation': card.displayOrientation,
            'templateId': card.templateId,
            'backgroundPath': '',
            'subtitle': card.subtitle,
            'issuer': card.issuer,
            'holderName': card.holderName,
            'barcode': card.barcode,
            'faceStyle': card.faceStyle,
            'inkMode': card.inkMode,
            'frontPath': '',
            'backPath': '',
          },
          blobs: blobs,
        ),
      );
    }
    return items;
  }

  @override
  Future<List<CardSyncItem>> exportRecords() async => [
    for (final record in _store.records())
      CardSyncItem(
        key: CardSyncItem.recordKey(record.uid),
        updatedMs: record.updatedAt.millisecondsSinceEpoch,
        payload: {
          'uid': record.uid,
          'title': record.title,
          'group': record.group,
          'fields': _fieldsJson(record.fields),
        },
      ),
  ];

  static String _fieldsJson(List<CardField> fields) {
    if (fields.isEmpty) return '[]';
    final buffer = StringBuffer('[');
    for (var i = 0; i < fields.length; i++) {
      if (i > 0) buffer.write(',');
      final field = fields[i];
      buffer.write(
        '{"name":${_quote(field.name)},"value":${_quote(field.value)}}',
      );
    }
    buffer.write(']');
    return buffer.toString();
  }

  static String _quote(String value) {
    final escaped = value
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\n', r'\n');
    return '"$escaped"';
  }

  // ── apply ─────────────────────────────────────────────────────────────────

  @override
  Future<int?> localUpdatedMs(String key) async {
    if (key.startsWith(CardSyncItem.cardKeyPrefix)) {
      return _store
          .cardByUid(key.substring(2))
          ?.updatedAt
          .millisecondsSinceEpoch;
    }
    if (key.startsWith(CardSyncItem.recordKeyPrefix)) {
      return _store
          .recordByUid(key.substring(2))
          ?.updatedAt
          .millisecondsSinceEpoch;
    }
    return null;
  }

  @override
  Future<void> applyCard(CardSyncItem item) async {
    final values = Map<String, Object?>.from(item.payload);
    values['uid'] = item.uid;
    values['updatedMs'] = item.updatedMs;
    // Image slots travel as hashes; the local file is the blob we just wrote.
    String pathFor(String slot) {
      final hash = item.blobs[slot];
      return hash == null || hash.isEmpty ? '' : _blobPath(hash);
    }

    values['frontPath'] = pathFor('front');
    values['backPath'] = pathFor('back');
    values['backgroundPath'] = pathFor('skin');
    _store.upsertByUid(values);
  }

  @override
  Future<void> applyRecord(CardSyncItem item) async {
    final values = Map<String, Object?>.from(item.payload);
    values['uid'] = item.uid;
    values['updatedMs'] = item.updatedMs;
    _store.upsertRecordByUid(values);
  }

  @override
  Future<void> applyDeletion(String key) async {
    if (key.startsWith(CardSyncItem.cardKeyPrefix)) {
      _store.deleteByUid(key.substring(2));
      return;
    }
    if (key.startsWith(CardSyncItem.recordKeyPrefix)) {
      _store.deleteRecordByUid(key.substring(2));
      return;
    }
  }

  // ── tombstones ────────────────────────────────────────────────────────────

  @override
  Future<void> recordDeletion(String key, int timeMs) =>
      _recordDeletion(key, timeMs: timeMs);

  Future<void> _recordDeletion(String key, {int? timeMs}) async {
    try {
      final store = getIt<SyncTombstoneStore>();
      final at = timeMs == null
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(timeMs);
      final row = key.startsWith(CardSyncItem.cardKeyPrefix)
          ? SyncTombstone.forCard(key.substring(2), at: at)
          : SyncTombstone.forRecord(key.substring(2), at: at);
      await store.putAll([row]);
    } catch (_) {
      // Sync is optional; a missing store just means "nothing to announce".
    }
  }

  // ── blobs ─────────────────────────────────────────────────────────────────

  String _blobPath(String hash) => p.join(_store.photoDir, 'blob-$hash.bin');

  @override
  bool hasBlob(String hash) {
    if (hash.isEmpty) return false;
    final file = File(_blobPath(hash));
    return file.existsSync() && file.lengthSync() > 0;
  }

  @override
  Future<Uint8List?> readBlob(String hash) async {
    final file = File(_blobPath(hash));
    if (!file.existsSync()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> writeBlob(String hash, Uint8List bytes) async {
    if (hash.isEmpty) return;
    final file = File(_blobPath(hash));
    if (file.existsSync() && file.lengthSync() == bytes.length) return;
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  /// Copies a local picture into the content addressed store so the engine can
  /// upload it. Cheap after the first sync: one stat, no read.
  void _ensureBlobFile(String sourcePath, String hash) {
    try {
      final target = File(_blobPath(hash));
      if (target.existsSync() && target.lengthSync() > 0) return;
      final source = File(sourcePath);
      if (!source.existsSync()) return;
      // Already the blob itself (a card pulled from another device points
      // straight at it); copying a file onto itself would throw.
      if (p.equals(source.path, target.path)) return;
      target.parent.createSync(recursive: true);
      source.copySync(target.path);
    } catch (_) {
      // A picture that cannot be copied simply travels without its bytes; the
      // card itself still syncs.
    }
  }

  @override
  Future<String?> hashOfPath(String path) async => _hashOfPath(path);

  /// Cheap content id: sampled FNV-1a over the bytes plus the exact length.
  ///
  /// Sampling keeps a 5 MB photo at a few hundred thousand operations instead
  /// of five million; the length is part of the id, so a collision would need
  /// two different files with identical size and identical every-seventh byte.
  static String? _hashOfPath(String path) {
    if (path.isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    var hash = 2166136261;
    for (var i = 0; i < bytes.length; i += 7) {
      hash = ((hash ^ bytes[i]) * 16777619) & 0xFFFFFFFF;
    }
    final h = hash.toRadixString(16).padLeft(8, '0');
    return '$h${bytes.length.toRadixString(16)}';
  }
}
