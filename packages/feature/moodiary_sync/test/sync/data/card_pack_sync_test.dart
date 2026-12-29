import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_sync/src/data/card_pack_sync.dart';
import 'package:moodiary_sync/src/data/codec.dart';
import 'package:moodiary_sync/src/data/incremental_engine.dart';
import 'package:moodiary_sync/src/data/sync_logger.dart';

import '../sync_test_harness.dart';

/// A card pack that lives in memory: stands in for the app's SQLite store so the
/// engine can be exercised without Flutter plugins.
class FakeCardPack implements CardPackSyncBridge {
  FakeCardPack();

  final Map<String, CardSyncItem> cards = {};
  final Map<String, CardSyncItem> records = {};
  final Map<String, Uint8List> blobs = {};
  final List<String> deleted = [];
  final List<String> announced = [];

  void addCard(String uid, {int updatedMs = 0, String? frontHash}) {
    cards[CardSyncItem.cardKey(uid)] = CardSyncItem(
      key: CardSyncItem.cardKey(uid),
      updatedMs: updatedMs,
      payload: {'uid': uid, 'title': 'Card $uid', 'number': '6222$uid'},
      blobs: {if (frontHash != null) 'front': frontHash},
    );
  }

  void addRecord(String uid, {int updatedMs = 0}) {
    records[CardSyncItem.recordKey(uid)] = CardSyncItem(
      key: CardSyncItem.recordKey(uid),
      updatedMs: updatedMs,
      payload: {'uid': uid, 'title': 'Record $uid'},
    );
  }

  @override
  Future<List<CardSyncItem>> exportCards() async => cards.values.toList();

  @override
  Future<List<CardSyncItem>> exportRecords() async => records.values.toList();

  @override
  Future<int?> localUpdatedMs(String key) async =>
      cards[key]?.updatedMs ?? records[key]?.updatedMs;

  @override
  Future<void> applyCard(CardSyncItem item) async => cards[item.key] = item;

  @override
  Future<void> applyRecord(CardSyncItem item) async => records[item.key] = item;

  @override
  Future<void> applyDeletion(String key) async {
    deleted.add(key);
    cards.remove(key);
    records.remove(key);
  }

  @override
  Future<void> recordDeletion(String key, int timeMs) async {
    announced.add(key);
  }

  @override
  bool hasBlob(String hash) => blobs.containsKey(hash);

  @override
  Future<Uint8List?> readBlob(String hash) async => blobs[hash];

  @override
  Future<void> writeBlob(String hash, Uint8List bytes) async {
    blobs[hash] = bytes;
  }

  @override
  Future<String?> hashOfPath(String path) async => null;
}

void main() {
  late SyncLogger logger;
  late FakeRemoteBackend backend;

  setUp(() async {
    logger = (await setUpSyncEnv()).logger;
    await configureBackend(.webdav);
    backend = FakeRemoteBackend();
  });

  tearDown(() async {
    CardPackSyncBridge.instance = null;
    await tearDownSyncEnv();
  });

  IncrementalSyncEngine engineOn(
    FakeRemoteBackend backend, {
    FakeTombstoneStore? tombstones,
  }) {
    final store = tombstones ?? FakeTombstoneStore();
    return IncrementalSyncEngine(
      backend,
      logger: logger,
      diaryStore: FakeDiaryStore(const [], store),
      categoryStore: FakeCategoryStore(const [], store),
      placeStore: FakePlaceStore(const [], store),
      tombstoneStore: store,
      mediaFiles: FakeMediaFiles(),
      cipherProvider: () async => SyncCipher.plaintext,
      concurrency: 4,
    );
  }

  test('push uploads cards, records and their images', () async {
    final pack = FakeCardPack()
      ..addCard('a1', updatedMs: 1000, frontHash: 'hashFront')
      ..addRecord('r1', updatedMs: 1000);
    pack.blobs['hashFront'] = Uint8List.fromList([1, 2, 3]);
    CardPackSyncBridge.instance = pack;

    final report = await engineOn(backend).push();

    expect(report.pushed.cards, 1);
    expect(report.pushed.records, 1);
    expect(backend.objects.containsKey('card/a1.json'), isTrue);
    expect(backend.objects.containsKey('record/r1.json'), isTrue);
    expect(backend.objects.containsKey('cardblob/hashFront'), isTrue);
    final manifest = await InTestManifest.read(backend);
    expect(manifest, contains('k:a1'));
    expect(manifest, contains('r:r1'));
  });

  test('a second device pulls the rows and the image bytes', () async {
    final deviceA = FakeCardPack()
      ..addCard('a1', updatedMs: 1000, frontHash: 'hashFront');
    deviceA.blobs['hashFront'] = Uint8List.fromList([9, 8, 7]);
    CardPackSyncBridge.instance = deviceA;
    await engineOn(backend).push();

    final deviceB = FakeCardPack();
    CardPackSyncBridge.instance = deviceB;
    final report = await engineOn(backend).pull();

    expect(report.pulled.cards, 1);
    expect(deviceB.cards.containsKey('k:a1'), isTrue);
    expect(deviceB.cards['k:a1']!.blobs['front'], 'hashFront');
    expect(deviceB.blobs['hashFront'], [9, 8, 7]);
  });

  test('a tombstone deletes the card on the other device', () async {
    final tombstones = FakeTombstoneStore();
    final deviceA = FakeCardPack()..addCard('a1', updatedMs: 1000);
    CardPackSyncBridge.instance = deviceA;
    await engineOn(backend, tombstones: tombstones).push();

    // A deletes locally and announces it at a later time.
    deviceA.cards.remove('k:a1');
    await tombstones.putAll([SyncTombstone.forCard('a1', at: atMs(5000))]);
    CardPackSyncBridge.instance = deviceA;
    await engineOn(backend, tombstones: tombstones).push();

    final deviceB = FakeCardPack()..addCard('a1', updatedMs: 1000);
    CardPackSyncBridge.instance = deviceB;
    await engineOn(backend).pull();
    expect(deviceB.cards.containsKey('k:a1'), isFalse);
    expect(deviceB.deleted, contains('k:a1'));
  });
}

/// Reads the manifest the engine wrote, through its own key layout.
abstract final class InTestManifest {
  static Future<List<String>> read(FakeRemoteBackend backend) async {
    final bytes = backend.objects['manifest.json'];
    if (bytes == null) return const [];
    final decoded = await SyncCipher.plaintext.decode(bytes);
    if (decoded is! Map) return const [];
    final entries = decoded['entries'];
    if (entries is! Map) return const [];
    return entries.keys.cast<String>().toList();
  }
}
