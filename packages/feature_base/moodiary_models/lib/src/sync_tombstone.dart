import 'package:freezed_annotation/freezed_annotation.dart';

part 'sync_tombstone.freezed.dart';
part 'sync_tombstone.g.dart';

@freezed
abstract class SyncTombstone with _$SyncTombstone {
  const factory SyncTombstone({
    required String key,
    required int timeMs,
    required List<String> pushedBackends,
  }) = _SyncTombstone;

  const SyncTombstone._();

  static const String diaryPrefix = 'd:';
  static const String categoryPrefix = 'c:';
  static const String placePrefix = 'p:';
  static const String cardPrefix = 'k:';
  static const String recordPrefix = 'r:';

  static String diaryKey(String diaryId) => '$diaryPrefix$diaryId';
  static String categoryKey(String categoryId) => '$categoryPrefix$categoryId';
  static String placeKey(String placeId) => '$placePrefix$placeId';
  static String cardKey(String uid) => '$cardPrefix$uid';
  static String recordKey(String uid) => '$recordPrefix$uid';

  factory SyncTombstone.forDiary(String diaryId, {required DateTime at}) =>
      SyncTombstone(
        key: diaryKey(diaryId),
        timeMs: at.millisecondsSinceEpoch,
        pushedBackends: const [],
      );

  factory SyncTombstone.forCategory(
    String categoryId, {
    required DateTime at,
  }) => SyncTombstone(
    key: categoryKey(categoryId),
    timeMs: at.millisecondsSinceEpoch,
    pushedBackends: const [],
  );

  factory SyncTombstone.forPlace(String placeId, {required DateTime at}) =>
      SyncTombstone(
        key: placeKey(placeId),
        timeMs: at.millisecondsSinceEpoch,
        pushedBackends: const [],
      );

  factory SyncTombstone.forCard(String uid, {required DateTime at}) =>
      SyncTombstone(
        key: cardKey(uid),
        timeMs: at.millisecondsSinceEpoch,
        pushedBackends: const [],
      );

  factory SyncTombstone.forRecord(String uid, {required DateTime at}) =>
      SyncTombstone(
        key: recordKey(uid),
        timeMs: at.millisecondsSinceEpoch,
        pushedBackends: const [],
      );

  TombstoneKind? get kind {
    if (key.length < 2) return null;
    return switch (key.substring(0, 2)) {
      diaryPrefix => .diary,
      categoryPrefix => .category,
      placePrefix => .place,
      cardPrefix => .card,
      recordPrefix => .record,
      _ => null,
    };
  }

  String get entityId => key.substring(2);

  factory SyncTombstone.fromJson(Map<String, dynamic> json) =>
      _$SyncTombstoneFromJson(json);
}

enum TombstoneKind { diary, category, place, card, record }
