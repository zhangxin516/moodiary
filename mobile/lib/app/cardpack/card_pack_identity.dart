/// Identity of a card-pack entry, kept deliberately dependency-free so it can be
/// checked without Flutter or a database.
///
/// Restoring a backup must not double the pack, so entries are matched by what
/// they contain: id, timestamps and photo paths are all ignored.
library;

String cardIdentity({
  required String title,
  required String number,
  required String expiry,
  required String note,
}) => [title, number, expiry, note].map((part) => part.trim()).join('\u0001');

String recordIdentity({
  required String title,
  required String group,
  required List<(String, String)> fields,
}) {
  // Field order is not identity: reordering rows must not look like a new
  // record on the next restore.
  final parts = [
    for (final field in fields) '${field.$1.trim()}=${field.$2.trim()}',
  ]..sort();
  return [title.trim(), group.trim(), parts.join('\u0002')].join('\u0001');
}
