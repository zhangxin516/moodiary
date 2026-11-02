import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_backup.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';

CardEntry card({
  int id = 1,
  String title = 'Cafe',
  String number = '8800 1234',
  String expiry = '12/2027',
  String note = '',
  String front = '/a/front.jpg',
}) => CardEntry(
  id: id,
  title: title,
  number: number,
  expiry: expiry,
  note: note,
  frontPath: front,
  backPath: '',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

CardRecord record({
  int id = 1,
  String title = 'ID_card',
  String group = 'ID',
  List<CardField> fields = const [
    CardField(name: 'ID_number', value: '110101'),
    CardField(name: 'Account', value: 'user'),
  ],
}) => CardRecord(
  id: id,
  title: title,
  group: group,
  fields: fields,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  group('恢复去重键', () {
    test('同一张卡（id、照片路径不同）得到同一个键', () {
      final a = CardPackBackupAddon.cardKey(card(id: 1, front: '/a/1.jpg'));
      final b = CardPackBackupAddon.cardKey(card(id: 9, front: '/b/2.jpg'));
      expect(a, b);
    });

    test('卡号不同则是两张卡', () {
      expect(
        CardPackBackupAddon.cardKey(card(number: '1111')),
        isNot(CardPackBackupAddon.cardKey(card(number: '2222'))),
      );
    });

    test('首尾空格不影响判重', () {
      expect(
        CardPackBackupAddon.cardKey(card(title: ' Cafe ')),
        CardPackBackupAddon.cardKey(card(title: 'Cafe')),
      );
    });

    test('同一条记录（id 不同、字段顺序不同）得到同一个键', () {
      final a = CardPackBackupAddon.recordKey(record(id: 1));
      final b = CardPackBackupAddon.recordKey(
        record(
          id: 7,
          fields: const [
            CardField(name: 'Account', value: 'user'),
            CardField(name: 'ID_number', value: '110101'),
          ],
        ),
      );
      expect(a, b);
    });

    test('分类不同则是两条记录', () {
      expect(
        CardPackBackupAddon.recordKey(record(group: 'ID')),
        isNot(CardPackBackupAddon.recordKey(record(group: '账号'))),
      );
    });

    test('字段值变了就是另一条', () {
      expect(
        CardPackBackupAddon.recordKey(record()),
        isNot(
          CardPackBackupAddon.recordKey(
            record(
              fields: const [
                CardField(name: 'ID_number', value: '999999'),
                CardField(name: 'Account', value: 'user'),
              ],
            ),
          ),
        ),
      );
    });

    test('用集合模拟两次恢复：第二次不再新增', () {
      final known = <String>{};
      final incoming = [card(), card(id: 2, front: '/x/y.jpg')];
      final first = incoming.where((c) => known.add(
        CardPackBackupAddon.cardKey(c),
      )).length;
      final second = incoming.where((c) => known.add(
        CardPackBackupAddon.cardKey(c),
      )).length;
      expect(first, 1, reason: '同一内容的两条只应插入一条');
      expect(second, 0, reason: '再恢复一次不应再插入');
    });
  });
}
