import 'dart:convert';
import 'dart:typed_data';

/// One synced card or card record.
///
/// The payload is the row as the card pack knows it, minus anything local: file
/// paths never travel between devices (they are absolute and machine specific),
/// so images are referenced by content hash and shipped separately as blobs.
class CardSyncItem {
  const CardSyncItem({
    required this.key,
    required this.updatedMs,
    required this.payload,
    this.blobs = const {},
  });

  /// `k:<uid>` for a card, `r:<uid>` for a record.
  final String key;

  final int updatedMs;

  /// Everything needed to rebuild the row on another device.
  final Map<String, Object?> payload;

  /// Slot (`front` / `back` / `skin`) → content hash.
  final Map<String, String> blobs;

  bool get isCard => key.startsWith(cardKeyPrefix);

  bool get isRecord => key.startsWith(recordKeyPrefix);

  static const String cardKeyPrefix = 'k:';
  static const String recordKeyPrefix = 'r:';

  static String cardKey(String uid) => '$cardKeyPrefix$uid';

  static String recordKey(String uid) => '$recordKeyPrefix$uid';

  /// The uid part of the key.
  String get uid => key.substring(2);

  Map<String, Object?> toJson() => {
    'k': key,
    't': updatedMs,
    'p': payload,
    if (blobs.isNotEmpty) 'b': blobs,
  };

  static CardSyncItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['k'];
    final timeMs = raw['t'];
    final payload = raw['p'];
    if (key is! String || timeMs is! int || payload is! Map) return null;
    if (!key.startsWith(cardKeyPrefix) && !key.startsWith(recordKeyPrefix)) {
      return null;
    }
    final blobsRaw = raw['b'];
    final blobs = <String, String>{};
    if (blobsRaw is Map) {
      for (final entry in blobsRaw.entries) {
        if (entry.key is String && entry.value is String) {
          blobs[entry.key as String] = entry.value as String;
        }
      }
    }
    return CardSyncItem(
      key: key,
      updatedMs: timeMs,
      payload: payload.cast<String, Object?>(),
      blobs: blobs,
    );
  }

  static Uint8List encode(CardSyncItem item) =>
      Uint8List.fromList(utf8.encode(jsonEncode(item.toJson())));
}

/// What the sync engine needs from the card pack, and nothing more.
///
/// `moodiary_sync` must not know about the card SQLite database, so the app
/// installs an implementation at start-up. When no implementation is installed
/// the engine simply skips the card pack, which is exactly the behaviour of
/// older builds.
abstract interface class CardPackSyncBridge {
  /// Installed by the app; `null` means "this build has no card pack".
  static CardPackSyncBridge? instance;

  /// Rows to push, already carrying their content hashes.
  Future<List<CardSyncItem>> exportCards();

  Future<List<CardSyncItem>> exportRecords();

  /// Local modification time for a key, or null when the row is gone.
  Future<int?> localUpdatedMs(String key);

  /// Rebuild a card from a remote payload (insert or update by uid).
  Future<void> applyCard(CardSyncItem item);

  Future<void> applyRecord(CardSyncItem item);

  /// The remote row was deleted; drop it locally without echoing a tombstone.
  Future<void> applyDeletion(String key);

  /// Local row was deleted; remember it so the deletion reaches other devices.
  Future<void> recordDeletion(String key, int timeMs);

  bool hasBlob(String hash);

  Future<Uint8List?> readBlob(String hash);

  Future<void> writeBlob(String hash, Uint8List bytes);

  /// Content hash for a file, or null when it is missing. Empty string means
  /// "no image".
  Future<String?> hashOfPath(String path);
}
