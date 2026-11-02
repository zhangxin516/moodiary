import 'package:moodiary_diary/moodiary_diary.dart' show SearchExtraHit, SearchExtraSource;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_pages.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:mui/mui.dart';

/// Puts the card pack into the global search: cards and records both.
class CardPackSearchSource implements SearchExtraSource {
  const CardPackSearchSource();

  @override
  String get id => 'cardpack';

  @override
  String sectionLabel(BuildContext context) => context.l10n.app.cardPackTitle;

  @override
  List<SearchExtraHit> search(String query) {
    final store = CardPackStore.instance;
    return [
      for (final card in store.searchCards(query))
        SearchExtraHit(
          sourceId: id,
          icon: LucideIcons.creditCard,
          title: card.title.isEmpty
              ? '—'
              : card.title,
          subtitle: [
            if (card.number.isNotEmpty) card.number,
            if (card.expiry.isNotEmpty) card.expiry,
          ].join(' · '),
          onTap: (context) => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => CardDetailPage(card: card)),
          ),
        ),
      for (final record in store.searchRecords(query))
        SearchExtraHit(
          sourceId: id,
          icon: LucideIcons.notebookPen,
          title: record.title.isEmpty ? '—' : record.title,
          subtitle: [
            if (record.group.isNotEmpty) record.group,
            record.summary,
          ].where((part) => part.isNotEmpty).join(' · '),
          onTap: (context) => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => RecordDetailPage(record: record)),
          ),
        ),
    ];
  }
}
