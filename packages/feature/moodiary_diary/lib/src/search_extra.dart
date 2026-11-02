import 'package:flutter/widgets.dart';

/// A hit contributed to the search page by a feature other than diaries.
class SearchExtraHit {
  const SearchExtraHit({
    required this.title,
    required this.subtitle,
    required this.sourceId,
    this.icon,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String sourceId;
  final IconData? icon;
  final void Function(BuildContext context)? onTap;
}

/// Lets another feature put its own results into the global search page.
///
/// The source is queried synchronously: local collections are small, and a
/// future per keystroke would make the list flicker.
abstract interface class SearchExtraSource {
  String get id;

  /// Label drawn above this source's hits, e.g. "卡包".
  String sectionLabel(BuildContext context);

  List<SearchExtraHit> search(String query);
}

abstract final class SearchExtraSources {
  static final List<SearchExtraSource> all = <SearchExtraSource>[];

  static void register(SearchExtraSource source) {
    if (all.any((existing) => existing.id == source.id)) return;
    all.add(source);
  }

  static List<SearchExtraHit> searchAll(String query) {
    if (query.trim().isEmpty) return const [];
    final hits = <SearchExtraHit>[];
    for (final source in all) {
      try {
        hits.addAll(source.search(query));
      } catch (_) {
        // A broken source must never break the search page.
      }
    }
    return hits;
  }
}
