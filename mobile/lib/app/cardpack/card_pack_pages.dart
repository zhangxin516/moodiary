import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';

import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/cardpack/card_compose_page.dart';
import 'package:moodiary_mobile/app/cardpack/card_face.dart';
import 'package:moodiary_mobile/app/cardpack/card_image_probe.dart';
import 'package:moodiary_mobile/app/cardpack/card_layout.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_importer.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:moodiary_mobile/app/cardpack/card_scan_ai.dart';
import 'package:moodiary_mobile/app/cardpack/card_scan_models.dart';
import 'package:moodiary_mobile/app/common/scroll_affordances.dart';
import 'package:moodiary_picker/moodiary_picker.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

/// The card pack: what you carry, kept as photos plus the few fields worth
/// typing. It is a collection of its own \u2014 nothing here touches the diary.
class CardPackPage extends StatefulWidget {
  const CardPackPage({super.key, this.onOpenEditor});

  /// The dock's trailing button creates a card, so the shell owns navigation.
  final VoidCallback? onOpenEditor;

  @override
  State<CardPackPage> createState() => CardPackPageState();
}

class CardPackPageState extends State<CardPackPage> {
  List<CardEntry> _cards = const [];
  List<CardRecord> _records = const [];
  int _tab = 0;

  /// Rebuilds the two lists whenever a sync finishes, so pulled cards and
  /// records appear without restarting the app.
  late final ValueListenable<SyncStatus> _syncStatus = getIt<SyncRunner>()
      .status;
  bool _syncWasRunning = false;

  /// Empty means "every group".
  String _group = '';

  /// 1 = one wide card per row, 2 = bank-card tiles side by side.
  int _columns = MoodiaryKVs.cardPackColumns.get() ?? 2;

  final _pageController = PageController();

  /// One controller per tab, so the rail and the bubble always act on the list
  /// the user is actually looking at.
  final _cardScroll = ScrollController();
  final _recordScroll = ScrollController();

  bool _showBackToTop = false;

  /// The bubble appears once the list is past roughly one screenful.
  static const double _backToTopAfter = 520;

  /// Records: compact rows (true) or the full cards (false).
  bool _compact = MoodiaryKVs.cardPackRecordCompact.get() ?? false;

  /// 0 = last modified, 1 = created, 2 = title.
  int _sort = MoodiaryKVs.cardPackSort.get() ?? 0;

  /// Ids picked on the cards tab and on the records tab. A non-empty set means
  /// the page is in selection mode \u2014 the same rule the diary feed uses, so the
  /// two pages behave alike.
  final Set<int> _pickedCards = <int>{};
  final Set<int> _pickedRecords = <int>{};

  /// Inline search: scoped to the visible tab and dropped when the tab or the
  /// field closes, so a filter can never keep running out of sight.
  bool _searching = false;
  String _query = '';
  final _searchController = TextEditingController();

  /// Card id → the cover's real pixel size, for laying out its frame.
  final Map<int, ImageSize?> _sizes = <int, ImageSize?>{};
  int _probeRun = 0;

  Set<int> get _picked => _tab == 0 ? _pickedCards : _pickedRecords;

  bool get _selecting => _picked.isNotEmpty;

  bool get _filtering => _query.trim().isNotEmpty;

  /// Cards after the inline search, or all of them.
  List<CardEntry> get _visibleCards {
    if (!_filtering) return _cards;
    final hits = CardPackStore.instance
        .searchCards(_query)
        .where((card) => _cards.any((c) => c.id == card.id))
        .toList();
    return hits;
  }

  List<CardRecord> get _visibleRecords {
    final scoped = _group.isEmpty
        ? _records
        : _records.where((r) => r.group == _group).toList();
    if (!_filtering) return scoped;
    final hits = CardPackStore.instance
        .searchRecords(_query)
        .map((record) => record.id)
        .toSet();
    return scoped.where((r) => hits.contains(r.id)).toList();
  }

  List<int> get _visibleIds => _tab == 0
      ? [for (final card in _visibleCards) card.id]
      : [for (final record in _visibleRecords) record.id];

  void _clearSelection() {
    if (_pickedCards.isEmpty && _pickedRecords.isEmpty) return;
    setState(() {
      _pickedCards.clear();
      _pickedRecords.clear();
    });
  }

  void _togglePick(int id) {
    final target = _tab == 0 ? _pickedCards : _pickedRecords;
    setState(() {
      if (!target.remove(id)) target.add(id);
    });
  }

  void _enterSelection(int id) {
    setState(() => _picked.add(id));
  }

  void _goTo(int index) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    setState(() {
      _tab = index;
      // Search belongs to one tab: leaving it drops the filter and the field,
      // otherwise the list would look empty for no visible reason.
      _endSearch(rebuild: false);
    });
  }

  @override
  void dispose() {
    _syncStatus.removeListener(_onSyncStatus);
    _cardScroll
      ..removeListener(_onScroll)
      ..dispose();
    _recordScroll.dispose();
    _pageController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _cardScroll.addListener(_onScroll);
    reload();
    // Cards and records arrive in the background: without this the list keeps
    // showing what it read at start-up, and a finished sync looks like nothing
    // happened until the app is restarted.
    _syncWasRunning = _syncStatus.value.isRunning;
    _syncStatus.addListener(_onSyncStatus);
  }

  void _onSyncStatus() {
    final running = _syncStatus.value.isRunning;
    final finished = _syncWasRunning && !running;
    _syncWasRunning = running;
    if (finished && mounted) reload();
  }

  /// Only the visible tab can be scrolled, so either controller may report.
  void _onScroll() {
    final scroll = _tab == 0 ? _cardScroll : _recordScroll;
    final show = scroll.hasClients && scroll.offset > _backToTopAfter;
    if (show != _showBackToTop) setState(() => _showBackToTop = show);
  }

  void _backToTop() {
    final scroll = _tab == 0 ? _cardScroll : _recordScroll;
    if (!scroll.hasClients) return;
    scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  /// The rail and the bubble follow the tab switch.
  bool _recordListenerAttached = false;

  void _attachRecordScroll() {
    if (!_recordListenerAttached) {
      _recordScroll.addListener(_onScroll);
      _recordListenerAttached = true;
    }
    _onScroll();
  }

  void reload() {
    final cards = CardPackStore.instance.all(sort: _sort);
    setState(() {
      _cards = cards;
      _records = CardPackStore.instance.records(sort: _sort);
    });
    _resolveSizes(cards);
  }

  /// Probe every cover once per load.
  ///
  /// The tile needs the picture's real proportions to size its frame, so this
  /// collects [ImageSize] rather than a single "portrait" flag. Replacing a
  /// cover, re-cropping it or rotating it writes a new/updated file, and the
  /// probe cache keys on path + mtime, so the next load sees the new shape.
  Future<void> _resolveSizes(List<CardEntry> cards) async {
    final run = ++_probeRun;
    final resolved = <int, ImageSize?>{};
    for (final card in cards) {
      resolved[card.id] = await CardImageProbe.sizeOf(card.coverPath);
    }
    if (!mounted || run != _probeRun) return;
    var changed = false;
    for (final entry in resolved.entries) {
      final previous = _sizes[entry.key];
      final next = entry.value;
      if (previous?.width == next?.width && previous?.height == next?.height) {
        continue;
      }
      _sizes[entry.key] = next;
      changed = true;
    }
    if (changed) setState(() {});
  }

  ImageSize? _sizeOf(CardEntry card) => _sizes[card.id];

  // ── search ────────────────────────────────────────────────────────────────

  void _startSearch() {
    setState(() => _searching = true);
  }

  void _endSearch({bool rebuild = true}) {
    _searchController.clear();
    _query = '';
    _searching = false;
    if (rebuild) setState(() {});
  }

  void _onQueryChanged(String value) {
    setState(() {
      _query = value;
      _pickedCards.clear();
      _pickedRecords.clear();
    });
  }

  // ── creation ──────────────────────────────────────────────────────────────

  /// The dock's trailing button creates whatever the visible tab collects.
  /// Both it and the toolbar "+" land here, so the two never drift apart.
  Future<void> openEditor() async {
    if (_tab == 0) {
      await _pickNewCard();
    } else {
      await openRecordEditor();
    }
  }

  /// Two ways in: start from a built-in template, or start from a skin image
  /// the user already has (their own picture, or one an external AI drew with
  /// the prompt the compose page hands out).
  Future<void> _pickNewCard() async {
    final l10n = context.l10n.app;
    final choice = await MSheet.picker<String>(
      context,
      title: l10n.cardPackAdd,
      options: [
        MSheetOption(
          value: 'template',
          label: l10n.cardNewFromTemplate,
          subtitle: l10n.cardNewFromTemplateHint,
          icon: LucideIcons.layoutTemplate,
        ),
        MSheetOption(
          value: 'skin',
          label: l10n.cardNewFromSkin,
          subtitle: l10n.cardNewFromSkinHint,
          icon: LucideIcons.imagePlus,
        ),
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'template':
        await openCardEditor();
      case 'skin':
        await _importSkin();
    }
  }

  /// Pick a background image first, then land in the compose page with it
  /// already applied.
  Future<void> _importSkin() async {
    final images = await MAssetPicker.pickImages(context, maxAssets: 1);
    if (images.isEmpty || !mounted) return;
    final bytes = await images.first.readAsBytes();
    final path = await CardPackStore.instance.importPhoto(
      bytes,
      suffix: 'skin',
    );
    if (!mounted) return;
    await openCardEditor(null, path);
  }

  Future<void> openCardEditor([CardEntry? entry, String? skinPath]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            CardComposePage(entry: entry, pendingBackground: skinPath),
      ),
    );
    if (saved ?? false) reload();
  }

  Future<void> openRecordEditor([CardRecord? record]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RecordEditPage(record: record)),
    );
    if (saved ?? false) reload();
  }

  List<Widget> _recordSlivers() {
    final l10n = context.l10n.app;
    final groups = _orderedGroups();
    final visible = _visibleRecords;
    if (_records.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Empty(
            icon: LucideIcons.notebookPen,
            text: l10n.cardPackRecordEmpty,
            action: l10n.cardPackRecordNew,
            onAdd: () => openRecordEditor(),
          ),
        ),
      ];
    }
    // One entry for "every category": the leading chip. It is also the way into
    // the full category sheet, so the old trailing "全部分类" chip \u2014 a second,
    // redundant door \u2014 is gone. The chips after it are the remaining
    // categories, minus the one currently being shown.
    if (_filtering && visible.isEmpty) {
      return [
        const SliverFillRemaining(hasScrollBody: false, child: _NoHits()),
      ];
    }
    final quick = [
      for (final group in groups)
        if (group != _group) group,
    ];
    return [
      if (groups.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          sliver: SliverToBoxAdapter(
            child: SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: quick.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _groupSelectorChip(
                      label: _group.isEmpty ? l10n.cardPackAllGroups : _group,
                      active: _group.isNotEmpty,
                    );
                  }
                  final value = quick[index - 1];
                  return GestureDetector(
                    // Long press any group chip to drag the order around.
                    onLongPress: _reorderGroups,
                    child: ChoiceChip(
                      selected: false,
                      label: Text(value),
                      onSelected: (_) => setState(() => _group = value),
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
        sliver: SliverList.separated(
          itemCount: visible.length,
          separatorBuilder: (_, _) => SizedBox(height: _compact ? 6 : 10),
          itemBuilder: (context, index) {
            final record = visible[index];
            final picked = _pickedRecords.contains(record.id);
            void open() => _openRecord(record);
            if (_compact) {
              return _RecordRow(
                record: record,
                selecting: _selecting,
                selected: picked,
                onTap: _selecting ? () => _togglePick(record.id) : open,
                onLongPress: () => _enterSelection(record.id),
              );
            }
            return _RecordTile(
              record: record,
              selecting: _selecting,
              selected: picked,
              onTap: _selecting ? () => _togglePick(record.id) : open,
              onLongPress: () => _enterSelection(record.id),
            );
          },
        ),
      ),
    ];
  }

  Future<void> _openRecord(CardRecord record) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => RecordDetailPage(record: record)),
    );
    reload();
  }

  /// The leading category chip: it names the current filter and opens the full
  /// category sheet when tapped; long press still reorders.
  Widget _groupSelectorChip({required String label, required bool active}) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    final foreground = active ? colors.onPrimaryContainer : colors.onSurface;
    return GestureDetector(
      onLongPress: _reorderGroups,
      child: Material(
        color: active
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: _pickGroup,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active ? LucideIcons.folder : LucideIcons.inbox,
                  size: 15,
                  color: foreground,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: typography.labelLarge.onSurface.copyWith(
                    color: foreground,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(LucideIcons.chevronDown, size: 15, color: foreground),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    return PopScope(
      // Back closes the search field first, then selection; only then the page.
      canPop: !_selecting && !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_searching) {
          _endSearch();
        } else {
          _clearSelection();
        }
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: _selecting ? _selectionAppBar(context) : _normalAppBar(context),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: MSegmentGroup(
                height: 40,
                glass: true,
                borderRadius: BorderRadius.circular(12),
                children: [
                  MSegment(
                    selected: _tab == 0,
                    onTap: () => _goTo(0),
                    semanticLabel: l10n.cardPackTabCards,
                    child: Text(l10n.cardPackTabCards),
                  ),
                  MSegment(
                    selected: _tab == 1,
                    onTap: () => _goTo(1),
                    semanticLabel: l10n.cardPackTabRecords,
                    child: Text(l10n.cardPackTabRecords),
                  ),
                ],
              ),
            ),
            // Sync is a background thing: it only takes a line while it has
            // something to say, and costs zero height when idle.
            const _SyncStatusLine(),
            Expanded(
              child: Stack(
                children: [
                  // A PageView gives a real drag: the old hand-rolled
                  // onHorizontalDragEnd lost the gesture to the vertical scroll.
                  Positioned.fill(
                    child: PageView(
                      controller: _pageController,
                      onPageChanged: (index) {
                        setState(() {
                          _tab = index;
                          // A selection belongs to the tab it was made on, and
                          // so does a search: switching tabs drops both.
                          _pickedCards.clear();
                          _pickedRecords.clear();
                          _endSearch(rebuild: false);
                        });
                        _attachRecordScroll();
                      },
                      children: [
                        CustomScrollView(
                          controller: _cardScroll,
                          slivers: _cardSlivers(),
                        ),
                        CustomScrollView(
                          controller: _recordScroll,
                          slivers: _recordSlivers(),
                        ),
                      ],
                    ),
                  ),
                  // The same two affordances the diary feed has, so a long pack
                  // scrolls the same way everywhere.
                  BackToTopButton(visible: _showBackToTop, onTap: _backToTop),
                  FastScrollRail(
                    controller: _tab == 0 ? _cardScroll : _recordScroll,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _normalAppBar(BuildContext context) {
    final l10n = context.l10n.app;
    final count = _tab == 0 ? _cards.length : _records.length;
    final hits = _tab == 0 ? _visibleCards.length : _visibleRecords.length;
    if (_searching) return _searchAppBar(context, hits);
    return AppBar(
      titleSpacing: 16,
      title: Row(
        children: [
          Text(l10n.cardPackTitle),
          if (count > 0) ...[
            const SizedBox(width: 8),
            Text(
              '$count',
              style: context.theme.typography.bodySmall.onSurfaceVariant,
            ),
          ],
        ],
      ),
      actions: [
        IconButton(
          onPressed: _startSearch,
          icon: const Icon(LucideIcons.search),
          tooltip: l10n.cardPackSearch,
        ),
        IconButton(
          // Same entry as the dock's big "+": one creation flow, two doors.
          onPressed: () => openEditor(),
          icon: const Icon(LucideIcons.plus),
          tooltip: l10n.cardPackAdd,
        ),
        IconButton(
          onPressed: _openMore,
          icon: const Icon(LucideIcons.ellipsisVertical),
          tooltip: l10n.cardPackMore,
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// Search replaces the title row instead of covering the list, so the grid
  /// stays visible while typing and the hit count sits right next to the field.
  PreferredSizeWidget _searchAppBar(BuildContext context, int hits) {
    final l10n = context.l10n.app;
    return AppBar(
      leading: IconButton(
        tooltip: l10n.cardPackSearchClose,
        icon: const Icon(LucideIcons.arrowLeft),
        onPressed: _endSearch,
      ),
      title: TextField(
        controller: _searchController,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: _onQueryChanged,
        style: context.theme.typography.bodyMedium.onSurface,
        decoration: InputDecoration(
          hintText: _tab == 0
              ? l10n.cardPackSearchCardsHint
              : l10n.cardPackSearchRecordsHint,
          border: InputBorder.none,
          isDense: true,
        ),
      ),
      actions: [
        if (_filtering)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Text(
                '$hits',
                style: context.theme.typography.bodySmall.onSurfaceVariant,
              ),
            ),
          ),
        IconButton(
          tooltip: l10n.cardPackSearchClose,
          icon: const Icon(LucideIcons.x),
          onPressed: _filtering
              ? () {
                  _searchController.clear();
                  _onQueryChanged('');
                }
              : _endSearch,
        ),
      ],
    );
  }

  /// The diary feed's selection bar, wearing card-pack actions: everything is
  /// about the picked rows, nothing about the page.
  PreferredSizeWidget _selectionAppBar(BuildContext context) {
    final l10n = context.l10n.app;
    final picked = _picked.length;
    final visible = _visibleIds;
    final allPicked = visible.isNotEmpty && picked >= visible.length;
    return AppBar(
      leading: IconButton(
        tooltip: context.l10n.common.cancel,
        icon: const Icon(LucideIcons.x),
        onPressed: _clearSelection,
      ),
      title: Text(l10n.cardPackSelected(count: picked)),
      actions: [
        IconButton(
          tooltip: allPicked ? l10n.cardPackSelectNone : l10n.cardPackSelectAll,
          icon: Icon(
            allPicked ? LucideIcons.squareCheckBig : LucideIcons.listChecks,
          ),
          onPressed: () => setState(() {
            if (allPicked) {
              _picked.clear();
            } else {
              _picked
                ..clear()
                ..addAll(visible);
            }
          }),
        ),
        if (_tab == 0)
          IconButton(
            tooltip: l10n.cardPackCopyAll,
            icon: const Icon(LucideIcons.copy),
            onPressed: picked == 0 ? null : _exportPickedCards,
          )
        else
          IconButton(
            tooltip: l10n.cardPackMoveGroup,
            icon: const Icon(LucideIcons.folderInput),
            onPressed: picked == 0 ? null : _movePickedRecords,
          ),
        IconButton(
          tooltip: context.l10n.common.delete,
          icon: const Icon(LucideIcons.trash2),
          onPressed: picked == 0 ? null : _deletePicked,
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Future<void> _deletePicked() async {
    final l10n = context.l10n.app;
    final ids = _picked.toList();
    if (ids.isEmpty) return;
    final confirmed = await MAlert.confirm(
      context,
      title: l10n.cardPackDelete,
      message: l10n.cardPackDeleteSelected(count: ids.length),
      confirmLabel: context.l10n.common.delete,
      isDestructive: true,
    );
    if (!confirmed) return;
    final store = CardPackStore.instance;
    if (_tab == 0) {
      for (final card in _cards.where((c) => ids.contains(c.id)).toList()) {
        await store.delete(card);
      }
    } else {
      for (final record in _records.where((r) => ids.contains(r.id)).toList()) {
        store.deleteRecord(record);
      }
    }
    if (!mounted) return;
    _clearSelection();
    reload();
    toast.success(message: l10n.cardPackDeleted(count: ids.length));
  }

  Future<void> _exportPickedCards() async {
    final text = _cards
        .where((card) => _pickedCards.contains(card.id))
        .map(cardToText)
        .where((chunk) => chunk.trim().isNotEmpty)
        .join('\n\n');
    if (text.isEmpty) return;
    await copyToClipboard(context, text);
  }

  Future<void> _movePickedRecords() async {
    final l10n = context.l10n.app;
    final ids = _pickedRecords.toList();
    if (ids.isEmpty) return;
    final picked = await MSheet.picker<String>(
      context,
      title: l10n.cardPackMoveGroup,
      options: [
        MSheetOption(
          value: '',
          label: l10n.cardPackGroupNone,
          icon: LucideIcons.inbox,
        ),
        for (final group in _orderedGroups())
          MSheetOption(value: group, label: group, icon: LucideIcons.folder),
      ],
    );
    if (picked == null || !mounted) return;
    final store = CardPackStore.instance;
    var moved = 0;
    for (final record in _records.where((r) => ids.contains(r.id))) {
      if (record.group == picked) continue;
      store.updateRecord(record.copyWith(group: picked));
      moved++;
    }
    if (!mounted) return;
    _clearSelection();
    reload();
    toast.success(message: l10n.cardPackMoved(count: moved));
  }

  /// Groups in the order the user dragged them, with new ones appended.
  List<String> _orderedGroups() {
    final raw = CardPackStore.instance.recordGroups();
    final saved = MoodiaryKVs.cardPackGroupOrder.get() ?? '';
    if (saved.trim().isEmpty) return raw;
    List<String> order;
    try {
      final decoded = jsonDecode(saved);
      if (decoded is! List) return raw;
      order = [for (final e in decoded) e.toString()];
    } on FormatException {
      return raw;
    }
    final known = raw.toSet();
    return [
      for (final name in order)
        if (known.contains(name)) name,
      for (final name in raw)
        if (!order.contains(name)) name,
    ];
  }

  Future<void> _reorderGroups() async {
    final l10n = context.l10n.app;
    final names = List<String>.from(_orderedGroups());
    if (names.length < 2) return;
    // Same glass sheet as every other picker in the app: this used to be a raw
    // showModalBottomSheet, which read as a different product.
    await MSheet.show<void>(
      context,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.cardPackGroupOrder,
              style: sheetContext.theme.typography.titleLarge.onSurface,
            ),
            const SizedBox(height: 4),
            Text(
              l10n.cardPackGroupReorderHint,
              style: sheetContext.theme.typography.bodySmall.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            SizedBox(
              // Tall enough for every row, short enough to stay a sheet.
              height: (names.length * 56.0).clamp(
                112.0,
                MediaQuery.sizeOf(context).height * 0.5,
              ),
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: names.length,
                onReorderItem: (oldIndex, newIndex) {
                  final moved = names.removeAt(oldIndex);
                  names.insert(newIndex, moved);
                  // Persist immediately: the sheet has no OK button, and a
                  // half-finished drag should still survive.
                  MoodiaryKVs.cardPackGroupOrder.set(jsonEncode(names));
                  setState(() {});
                },
                itemBuilder: (context, index) => ListTile(
                  key: ValueKey(names[index]),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(LucideIcons.gripVertical, size: 18),
                  ),
                  title: Text(names[index]),
                  trailing: Text(
                    '${index + 1}',
                    style: sheetContext
                        .theme
                        .typography
                        .labelSmall
                        .onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickGroup() async {
    final l10n = context.l10n.app;
    final groups = _orderedGroups();
    final picked = await MSheet.picker<String>(
      context,
      title: l10n.cardPackAllGroups,
      selected: _group,
      options: [
        MSheetOption(
          value: '',
          label: l10n.cardPackAll,
          icon: LucideIcons.inbox,
        ),
        for (final group in groups)
          MSheetOption(value: group, label: group, icon: LucideIcons.folder),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      _group = picked;
      _pickedRecords.clear();
    });
  }

  Future<void> _pickSort() async {
    final l10n = context.l10n.app;
    final picked = await MSheet.picker<int>(
      context,
      title: l10n.cardPackSort,
      selected: _sort,
      options: [
        MSheetOption(
          value: 0,
          label: l10n.cardPackSortUpdated,
          icon: LucideIcons.clock,
        ),
        MSheetOption(
          value: 1,
          label: l10n.cardPackSortCreated,
          icon: LucideIcons.calendarPlus,
        ),
        MSheetOption(
          value: 2,
          label: l10n.cardPackSortName,
          icon: LucideIcons.arrowDownAZ,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    MoodiaryKVs.cardPackSort.set(picked);
    setState(() => _sort = picked);
    reload();
  }

  /// The grid's density: one wide card per row, or two side by side.
  Future<void> _pickCardColumns() async {
    final l10n = context.l10n.app;
    final picked = await MSheet.picker<int>(
      context,
      title: l10n.cardPackDisplayMode,
      selected: _columns,
      options: [
        MSheetOption(
          value: 2,
          label: l10n.cardPackDoubleColumn,
          icon: LucideIcons.layoutGrid,
        ),
        MSheetOption(
          value: 1,
          label: l10n.cardPackSingleColumn,
          icon: LucideIcons.rows3,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    MoodiaryKVs.cardPackColumns.set(picked);
    setState(() => _columns = picked);
  }

  /// How the records list pretends to be a list: one-line rows or full cards.
  Future<void> _pickRecordDensity() async {
    final l10n = context.l10n.app;
    final picked = await MSheet.picker<bool>(
      context,
      title: l10n.cardPackDisplayMode,
      selected: _compact,
      options: [
        MSheetOption(
          value: false,
          label: l10n.cardPackRecordFull,
          icon: LucideIcons.rows3,
        ),
        MSheetOption(
          value: true,
          label: l10n.cardPackRecordCompact,
          icon: LucideIcons.textAlignStart,
        ),
      ],
    );
    if (picked == null || !mounted) return;
    MoodiaryKVs.cardPackRecordCompact.set(picked);
    setState(() => _compact = picked);
  }

  /// Everything that used to sit in the toolbar, gathered into one sheet.
  /// Only what the visible tab can do is listed \u2014 a menu that offers a control
  /// the tab does not have is worse than no menu.
  Future<void> _openMore() async {
    final l10n = context.l10n.app;
    final status = getIt<SyncRunner>().status.value;
    final sortLabel = switch (_sort) {
      1 => l10n.cardPackSortCreated,
      2 => l10n.cardPackSortName,
      _ => l10n.cardPackSortUpdated,
    };
    final displayLabel = _tab == 0
        ? (_columns == 2
              ? l10n.cardPackDoubleColumn
              : l10n.cardPackSingleColumn)
        : (_compact ? l10n.cardPackRecordCompact : l10n.cardPackRecordFull);

    final action = await MSheet.show<String>(
      context,
      builder: (sheetContext) => MSheetScaffold<String>(
        title: l10n.cardPackMore,
        subtitle: _tab == 0 ? l10n.cardPackTabCards : l10n.cardPackTabRecords,
        actions: [MAction(label: sheetContext.muiL10n.cancel)],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _MoreTile(
              icon: status.isRunning
                  ? LucideIcons.loaderCircle
                  : LucideIcons.refreshCw,
              label: l10n.cardPackSync,
              value: status.isRunning
                  ? l10n.cardPackSyncRunning
                  : (status.last == null || status.last!.ok
                        ? ''
                        : l10n.cardPackSyncFailed),
              onTap: () => Navigator.of(sheetContext).pop('sync'),
            ),
            _MoreTile(
              icon: LucideIcons.cloudUpload,
              label: l10n.cardPackBackup,
              onTap: () => Navigator.of(sheetContext).pop('backup'),
            ),
            _MoreTile(
              icon: LucideIcons.clipboardPaste,
              label: l10n.cardPackImportTitle,
              onTap: () => Navigator.of(sheetContext).pop('import'),
            ),
            _MoreTile(
              icon: LucideIcons.copy,
              label: l10n.cardPackExportText,
              onTap: () => Navigator.of(sheetContext).pop('export'),
            ),
            _MoreTile(
              icon: LucideIcons.arrowUpWideNarrow,
              label: l10n.cardPackSort,
              value: sortLabel,
              onTap: () => Navigator.of(sheetContext).pop('sort'),
            ),
            _MoreTile(
              icon: _tab == 0 ? LucideIcons.layoutGrid : LucideIcons.rows3,
              label: l10n.cardPackDisplayMode,
              value: displayLabel,
              onTap: () => Navigator.of(sheetContext).pop('display'),
            ),
            if (_tab == 1)
              _MoreTile(
                icon: LucideIcons.listOrdered,
                label: l10n.cardPackGroupOrder,
                onTap: () => Navigator.of(sheetContext).pop('groups'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'sync':
        const SyncLogRoute().push(context);
      case 'backup':
        const BackupSyncRoute().push(context);
      case 'import':
        await _openTextImport();
      case 'export':
        await _exportVisibleText();
      case 'sort':
        await _pickSort();
      case 'display':
        _tab == 0 ? await _pickCardColumns() : await _pickRecordDensity();
      case 'groups':
        await _reorderGroups();
    }
  }

  Future<void> _openTextImport() async {
    final imported = await MSheet.show<int>(
      context,
      builder: (_) => const TextImportSheet(),
    );
    if ((imported ?? 0) > 0) reload();
  }

  /// Export means: the rows currently in front of the user, as text on the
  /// clipboard \u2014 the same per-row text the copy buttons produce, joined.
  Future<void> _exportVisibleText() async {
    final l10n = context.l10n.app;
    final chunks = _tab == 0
        ? [
            for (final card in _visibleCards)
              if (cardToText(card).trim().isNotEmpty) cardToText(card),
          ]
        : [
            for (final record in _visibleRecords)
              if (recordToText(record).trim().isNotEmpty) recordToText(record),
          ];
    if (chunks.isEmpty) {
      toast.info(message: l10n.cardPackExportEmpty);
      return;
    }
    await copyToClipboard(context, chunks.join('\n\n'));
  }

  List<Widget> _cardSlivers() {
    final l10n = context.l10n.app;
    final visible = _visibleCards;
    if (_cards.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Empty(
            icon: LucideIcons.walletMinimal,
            text: l10n.cardPackEmpty,
            action: l10n.cardPackAdd,
            onAdd: () => _pickNewCard(),
          ),
        ),
      ];
    }
    if (visible.isEmpty) {
      return [
        const SliverFillRemaining(hasScrollBody: false, child: _NoHits()),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
        sliver: SliverToBoxAdapter(child: _buildCardColumns(visible)),
      ),
    ];
  }

  /// Two columns with independent heights.
  ///
  /// A portrait card's frame is genuinely taller than a wide card's, so a fixed
  /// grid row could never fit both. Each card goes into whichever column is
  /// currently shorter, which is what keeps a mixed pack from developing a hole.
  Widget _buildCardColumns(List<CardEntry> visible) {
    const gap = 12.0;
    Widget tile(CardEntry card) => _CardTile(
      card: card,
      size: _sizeOf(card),
      selecting: _selecting,
      selected: _pickedCards.contains(card.id),
      onTap: _selecting ? () => _togglePick(card.id) : () => _openCard(card),
      onLongPress: () => _enterSelection(card.id),
    );

    if (_columns == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final card in visible) ...[
            tile(card),
            const SizedBox(height: gap),
          ],
        ],
      );
    }

    final left = <CardEntry>[];
    final right = <CardEntry>[];
    var leftHeight = 0.0;
    var rightHeight = 0.0;
    for (final card in visible) {
      final estimate = CardLayout.estimatedHeightFactor(
        card,
        size: _sizeOf(card),
      );
      if (leftHeight <= rightHeight) {
        left.add(card);
        leftHeight += estimate;
      } else {
        right.add(card);
        rightHeight += estimate;
      }
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final card in left) ...[
                tile(card),
                const SizedBox(height: gap),
              ],
            ],
          ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final card in right) ...[
                tile(card),
                const SizedBox(height: gap),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openCard(CardEntry card) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => CardDetailPage(card: card)));
    reload();
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.onAdd,
    this.icon = LucideIcons.walletMinimal,
    this.text = '',
    this.action = '',
  });

  final VoidCallback onAdd;
  final IconData icon;
  final String text;
  final String action;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 46,
            color: colors.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 14),
          Text(
            text,
            textAlign: TextAlign.center,
            style: context.theme.typography.bodyMedium.onSurfaceVariant,
          ),
          const SizedBox(height: 18),
          FilledButton.tonal(onPressed: onAdd, child: Text(action)),
        ],
      ),
    );
  }
}

/// "No card or record matches this search" \u2014 with a way out.
class _NoHits extends StatelessWidget {
  const _NoHits();

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            LucideIcons.searchX,
            size: 40,
            color: colors.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.app.cardPackSearchEmpty,
            style: context.theme.typography.bodyMedium.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// A sheet row with a label, an optional current value and a chevron —/// the more-menu's building block, matching the app's list sheets.
class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.value = '',
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typography = context.theme.typography;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: colors.surfaceContainerHighest,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(borderRadius: MuiRadius.md),
        child: MInkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 20, color: colors.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label, style: typography.bodyLarge.onSurface),
                ),
                if (value.isNotEmpty)
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: typography.bodySmall.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(width: 6),
                Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One thin line under the tab switch that reports background sync, and takes
/// no space at all when there is nothing to report.
class _SyncStatusLine extends StatefulWidget {
  const _SyncStatusLine();

  @override
  State<_SyncStatusLine> createState() => _SyncStatusLineState();
}

class _SyncStatusLineState extends State<_SyncStatusLine> {
  late final ValueListenable<SyncStatus> _status = getIt<SyncRunner>().status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: _status,
      builder: (context, status, _) {
        final running = status.running != null;
        final failed = !running && (status.last != null && !status.last!.ok);
        if (!running && !failed) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Row(
            children: [
              if (running)
                SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: colors.primary,
                  ),
                )
              else
                Icon(LucideIcons.cloudOff, size: 13, color: colors.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  running
                      ? l10n.cardPackSyncRunning
                      : (status.last?.message.isNotEmpty ?? false
                            ? status.last!.message
                            : l10n.cardPackSyncFailed),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.labelSmall.onSurfaceVariant
                      .copyWith(
                        color: running ? colors.onSurfaceVariant : colors.error,
                      ),
                ),
              ),
              if (failed)
                TextButton(
                  onPressed: () => const SyncLogRoute().push(context),
                  child: Text(l10n.cardPackSyncReview),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
    this.size,
  });

  final CardEntry card;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  /// The cover's real pixel size, when it could be measured.
  final ImageSize? size;

  @override
  Widget build(BuildContext context) {
    final typography = context.theme.typography;
    final l10n = context.l10n.app;
    final title = card.title.trim().isEmpty
        ? l10n.cardPackUntitled
        : card.title.trim();
    final aspect = CardLayout.frameAspect(card, size: size);

    // Template cards: the face already carries the text, so the tile *is* the
    // card — no caption, all the room goes to the face. A face with nothing
    // typed in yet still gets a caption, otherwise the tile is a blank box.
    if (card.isTemplateCard) {
      final face = CardFace(data: card.face);
      return _SelectableFrame(
        selecting: selecting,
        selected: selected,
        radius: MuiRadius.lg,
        child: MInkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: MuiRadius.lg,
          child: card.hasFaceText
              ? face
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    face,
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typography.titleSmall.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                ),
        ),
      );
    }

    return _SelectableFrame(
      selecting: selecting,
      selected: selected,
      radius: MuiRadius.lg,
      child: MGlassCard(
        onTap: onTap,
        onLongPress: onLongPress,
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // The photo gets the space: its frame follows the picture's own
            // proportions, so the rounded corners sit on the picture itself
            // instead of on empty letterboxing.
            _CardCover(
              path: card.coverPath,
              radius: MuiRadius.lg,
              aspectRatio: aspect,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: typography.titleSmall.onSurface,
              ),
            ),
            const SizedBox(height: 2),
          ],
        ),
      ),
    );
  }
}

/// The card's cover: the real photo when there is one, a stable placeholder
/// when there is not.
///
/// The frame is exactly as tall as the picture's own proportions, so
/// `BoxFit.contain` never letterboxes and the rounded clip lands on the image.
/// A pinned orientation or a very extreme photo can leave a little breathing
/// room, which is why the surface behind it is tinted.
class _CardCover extends StatelessWidget {
  const _CardCover({
    required this.path,
    required this.radius,
    required this.aspectRatio,
  });

  final String path;
  final BorderRadius radius;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: ClipRRect(
        borderRadius: radius,
        child: path.isEmpty
            ? _placeholder(colors, missing: true)
            : Image.file(
                File(path),
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
                alignment: Alignment.center,
                cacheWidth: 900,
                // A moved or deleted file must not blow up the column.
                errorBuilder: (context, _, _) =>
                    _placeholder(colors, missing: true),
                frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded || frame != null) return child;
                  return _placeholder(colors, missing: false);
                },
              ),
      ),
    );
  }

  Widget _placeholder(ColorScheme colors, {required bool missing}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceContainerHighest, colors.surfaceContainerLow],
        ),
      ),
      child: Center(
        child: Icon(
          missing ? LucideIcons.creditCard : LucideIcons.image,
          size: 22,
          color: colors.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

/// The selection skin shared by cards and records: a primary ring plus the same
/// round check mark the diary feed draws, so "picked" means one thing app-wide.
class _SelectableFrame extends StatelessWidget {
  const _SelectableFrame({
    required this.child,
    required this.selecting,
    required this.selected,
    required this.radius,
  });

  final Widget child;
  final bool selecting;
  final bool selected;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AnimatedContainer(
      duration: Durations.short3,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: selected ? colors.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: Stack(
        children: [
          child,
          if (selecting)
            Positioned(
              top: 6,
              right: 6,
              child: _SelectMark(selected: selected),
            ),
        ],
      ),
    );
  }
}

class _SelectMark extends StatelessWidget {
  const _SelectMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AnimatedContainer(
      duration: Durations.short3,
      curve: Curves.easeOut,
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? colors.primary : colors.surfaceContainerLowest,
        border: Border.all(
          color: selected ? colors.primary : colors.outline,
          width: 1.25,
        ),
      ),
      child: selected
          ? Icon(LucideIcons.check, size: 13, color: colors.onPrimary)
          : null,
    );
  }
}

class CardDetailPage extends StatefulWidget {
  const CardDetailPage({super.key, required this.card});

  final CardEntry card;

  @override
  State<CardDetailPage> createState() => _CardDetailPageState();
}

class _CardDetailPageState extends State<CardDetailPage> {
  late CardEntry _card = widget.card;

  /// The photos' real sizes, so this page frames them exactly the way the grid
  /// does — a tall card used to be shown inside a 1.586:1 box here.
  ImageSize? _frontSize;
  ImageSize? _backSize;

  @override
  void initState() {
    super.initState();
    _probeSizes();
  }

  Future<void> _probeSizes() async {
    final front = await CardImageProbe.sizeOf(_card.frontPath);
    final back = await CardImageProbe.sizeOf(_card.backPath);
    if (!mounted) return;
    setState(() {
      _frontSize = front;
      _backSize = back;
    });
  }

  List<CardEntry> _fresh() => CardPackStore.instance.all();

  void _reload() {
    final updated = _fresh().where((e) => e.id == _card.id).toList();
    if (updated.isEmpty) return;
    setState(() => _card = updated.first);
    _probeSizes();
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CardComposePage(entry: _card)),
    );
    if (saved ?? false) _reload();
  }

  Future<void> _delete() async {
    final l10n = context.l10n.app;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cardPackDelete),
        content: Text(l10n.cardPackDeleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.common.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cardPackDelete),
          ),
        ],
      ),
    );
    if (!(ok ?? false)) return;
    await CardPackStore.instance.delete(_card);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Scaffold(
      appBar: AppBar(
        title: Text(_card.title.isEmpty ? l10n.cardPackUntitled : _card.title),
        actions: [
          IconButton(
            onPressed: () => copyToClipboard(context, cardToText(_card)),
            icon: const Icon(LucideIcons.copy),
            tooltip: l10n.cardPackCopyAll,
          ),
          IconButton(
            onPressed: _edit,
            icon: const Icon(LucideIcons.pencilLine),
            tooltip: l10n.cardPackEdit,
          ),
          IconButton(
            onPressed: _delete,
            icon: const Icon(LucideIcons.trash2),
            tooltip: l10n.cardPackDelete,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // A template card is its face — the same renderer as the grid, so the
          // detail page can never disagree with the tile.
          if (_card.isTemplateCard) ...[
            CardFace(data: _card.face, radius: MuiRadius.lg),
            const SizedBox(height: 14),
            _Field(
              label: l10n.cardSubtitleField,
              value: _card.subtitle,
              onCopy: () => copyToClipboard(context, _card.subtitle),
            ),
            _Field(
              label: l10n.cardIssuerField,
              value: _card.issuer,
              onCopy: () => copyToClipboard(context, _card.issuer),
            ),
            _Field(
              label: l10n.cardHolderField,
              value: _card.holderName,
              onCopy: () => copyToClipboard(context, _card.holderName),
            ),
            _Field(
              label: l10n.cardBarcodeField,
              value: _card.barcode,
              onCopy: () => copyToClipboard(context, _card.barcode),
            ),
          ],
          if (_card.frontPath.isNotEmpty) ...[
            _Photo(
              path: _card.frontPath,
              label: l10n.cardPackFront,
              aspectRatio: CardLayout.frameAspect(_card, size: _frontSize),
            ),
            const SizedBox(height: 12),
          ],
          if (_card.backPath.isNotEmpty) ...[
            _Photo(
              path: _card.backPath,
              label: l10n.cardPackBack,
              aspectRatio: CardLayout.frameAspect(_card, size: _backSize),
            ),
            const SizedBox(height: 12),
          ],
          // "No photo" only makes sense for the old photo cards; a template card
          // has no photo by design and its face is the whole card.
          if (!_card.hasPhoto && !_card.isTemplateCard)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                l10n.cardPackNoPhoto,
                style: context.theme.typography.bodySmall.onSurfaceVariant,
              ),
            ),
          _Field(
            label: l10n.cardPackNumberField,
            value: _card.number,
            onCopy: () => copyToClipboard(context, _card.number),
          ),
          _Field(
            label: l10n.cardPackExpiryField,
            value: _card.expiryLabel,
            onCopy: () => copyToClipboard(context, _card.expiryLabel),
          ),
          for (final field in _card.fields)
            if (!field.isEmpty)
              _Field(
                label: field.name,
                value: field.value,
                onCopy: () => copyToClipboard(context, field.value),
              ),
          // What the scanner read stays visible even after the structured
          // fields were edited: the raw text is kept separately on purpose.
          if (_card.frontOcr.trim().isNotEmpty)
            _Field(
              label: '${l10n.cardPackFront} · ${l10n.cardScanOcrSection}',
              value: _card.frontOcr,
              onCopy: () => copyToClipboard(context, _card.frontOcr),
            ),
          if (_card.backOcr.trim().isNotEmpty)
            _Field(
              label: '${l10n.cardPackBack} · ${l10n.cardScanOcrSection}',
              value: _card.backOcr,
              onCopy: () => copyToClipboard(context, _card.backOcr),
            ),
          _Field(
            label: l10n.cardPackNoteField,
            value: _card.note,
            onCopy: () => copyToClipboard(context, _card.note),
          ),
        ],
      ),
    );
  }
}

/// A side of the card on its detail page.
///
/// The frame follows the card's own proportions (see [CardLayout]) instead of a
/// hard-coded bank-card ratio, so a portrait card stays portrait here and the
/// photo is shown whole rather than cropped to a landscape strip.
class _Photo extends StatelessWidget {
  const _Photo({
    required this.path,
    required this.label,
    required this.aspectRatio,
  });

  final String path;
  final String label;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    return MGlassCard(
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: aspectRatio,
            child: Image.file(
              File(path),
              fit: BoxFit.contain,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (context, _, _) => const SizedBox.shrink(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Text(
              label,
              style: context.theme.typography.labelSmall.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              label,
              style: context.theme.typography.labelSmall.onSurfaceVariant,
            ),
          ),
          _CopyValue(value: value, onCopy: onCopy),
        ],
      ),
    );
  }
}

/// A value that can be copied, drawn so that it looks that way: tinted pad,
/// monospaced digits, and a copy glyph that is always visible.
class _CopyValue extends StatelessWidget {
  const _CopyValue({
    required this.value,
    required this.onCopy,
    this.maxLines = 3,
  });

  final String value;
  final VoidCallback onCopy;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Material(
      color: colors.surfaceContainerHigh.withValues(alpha: 0.65),
      borderRadius: MuiRadius.md,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onCopy,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  value,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.bodyMedium.onSurface.copyWith(
                    fontFamily: 'monospace',
                    letterSpacing: 0.2,
                    height: 1.35,
                  ),
                ),
              ),
              IconButton(
                onPressed: onCopy,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  LucideIcons.copy,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CardEditPage extends StatefulWidget {
  const CardEditPage({super.key, this.entry, this.pendingFrontPath});

  final CardEntry? entry;

  /// A photo already saved by the caller (album import), used as the front of a
  /// brand-new card.
  final String? pendingFrontPath;

  @override
  State<CardEditPage> createState() => _CardEditPageState();
}

class _CardEditPageState extends State<CardEditPage> {
  late final _title = TextEditingController(text: widget.entry?.title ?? '');
  late final _number = TextEditingController(text: widget.entry?.number ?? '');
  late final _note = TextEditingController(text: widget.entry?.note ?? '');
  late String _front = widget.entry?.frontPath ?? widget.pendingFrontPath ?? '';
  late String _back = widget.entry?.backPath ?? '';
  late String _expiryMode = widget.entry?.expiryMode ?? cardExpiryNone;
  late String _expiryStart = widget.entry?.expiryStart ?? '';
  late String _expiryEnd = widget.entry?.expiryEnd ?? '';

  /// How the grid lays this card out. Only the tile changes \u2014 the photo itself
  /// is never rotated, cropped or stretched by this setting.
  late String _orientation = widget.entry?.displayOrientation ?? cardOrientAuto;

  /// Legacy free text, only shown when the card predates the date pickers.
  late String _legacyExpiry = widget.entry?.expiry ?? '';
  late final List<_DraftField> _extraFields = [
    for (final field in widget.entry?.fields ?? const <CardField>[])
      _DraftField(name: field.name, value: field.value),
  ];

  /// AI output that is not a field: kept so saving the card does not throw the
  /// model's reading away.
  late String _frontOcr = widget.entry?.frontOcr ?? '';
  late String _backOcr = widget.entry?.backOcr ?? '';
  late String _frontScan = widget.entry?.frontScan ?? '';
  late String _backScan = widget.entry?.backScan ?? '';
  late String _combined = widget.entry?.combined ?? '';

  /// Which AI job is running ('fix' or 'extract'), plus the last failure in
  /// words the user can act on.
  String? _aiBusy;
  String? _aiError;

  bool get _hasPhoto => _front.isNotEmpty || _back.isNotEmpty;

  @override
  void dispose() {
    _title.dispose();
    _number.dispose();
    _note.dispose();
    for (final field in _extraFields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _pick({required bool front}) async {
    final images = await MAssetPicker.pickImages(context, maxAssets: 1);
    if (images.isEmpty) return;
    final bytes = await images.first.readAsBytes();
    final path = await CardPackStore.instance.importPhoto(
      bytes,
      suffix: front ? 'front' : 'back',
    );
    setState(() {
      if (front) {
        _front = path;
      } else {
        _back = path;
      }
    });
  }

  Future<void> _shoot({required bool front}) async {
    final asset = await MoodiaryCamera.takePhoto();
    if (asset == null) return;
    final bytes = await asset.originBytes;
    if (bytes == null) return;
    final path = await CardPackStore.instance.importPhoto(
      bytes,
      suffix: front ? 'front' : 'back',
    );
    setState(() {
      if (front) {
        _front = path;
      } else {
        _back = path;
      }
    });
  }

  /// Job 2 — read the text and the fields. Never touches the photos, so it also
  /// works when the edge pass found nothing.
  Future<void> _aiExtract() async {
    if (!_hasPhoto || _aiBusy != null) return;
    final l10n = context.l10n.app;
    setState(() {
      _aiBusy = 'extract';
      _aiError = null;
    });
    try {
      final result = await CardScanAi.extract(
        frontPath: _front,
        backPath: _back.isEmpty ? null : _back,
      );
      if (!mounted) return;
      setState(() {
        _frontOcr = result.front.ocrText;
        _backOcr = result.back.ocrText;
        _frontScan = jsonEncode(result.front.toJson());
        _backScan = _back.isEmpty ? '' : jsonEncode(result.back.toJson());
        _combined = jsonEncode(
          result.combined
              .copyWith(
                title: result.combined.title.isEmpty
                    ? _title.text.trim()
                    : result.combined.title,
              )
              .toJson(),
        );
        final combined = result.combined;
        // A typed value always wins; the model only fills blanks.
        if (_title.text.trim().isEmpty) {
          _title.text = combined.title.isNotEmpty
              ? combined.title
              : result.front.title;
        }
        if (_number.text.trim().isEmpty) {
          _number.text = _numberFrom(result);
        }
        if (_legacyExpiry.trim().isEmpty) {
          _legacyExpiry = _expiryFrom(result);
        }
        if (_note.text.trim().isEmpty) {
          _note.text = combined.summary.isNotEmpty
              ? combined.summary
              : result.front.summary;
        }
        _mergeExtractedFields([
          ...combined.fields,
          ...result.front.fields,
          ...result.back.fields,
        ]);
      });
      if (result.front.failed && result.back.failed) {
        setState(() => _aiError = l10n.cardPackReadNothing);
      }
    } on CardScanException catch (exception) {
      if (!mounted) return;
      setState(
        () => _aiError = exception.reason == 'notConfigured'
            ? l10n.cardPackNoModel
            : '${l10n.cardScanExtractFailed}'
                  '${exception.detail.isEmpty ? '' : '\n${exception.detail}'}',
      );
    } finally {
      if (mounted) setState(() => _aiBusy = null);
    }
  }

  /// Adds model fields that are not on the form yet, keeping the user's values.
  void _mergeExtractedFields(List<CardSemanticField> fields) {
    final existing = {
      for (final field in _extraFields) field.nameCtrl.text.trim(),
    };
    for (final field in fields) {
      if (field.name.isEmpty || field.value.isEmpty) continue;
      if (!existing.add(field.name)) continue;
      _extraFields.add(_DraftField(name: field.name, value: field.value));
    }
  }

  String _numberFrom(CardScanResult result) {
    for (final field in [
      ...result.combined.fields,
      ...result.front.fields,
      ...result.back.fields,
    ]) {
      final name = field.name.toLowerCase();
      if (name.contains('卡号') ||
          name.contains('number') ||
          name.contains('编号') ||
          name.contains('账号')) {
        final value = field.value.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  String _expiryFrom(CardScanResult result) {
    for (final field in [
      ...result.combined.fields,
      ...result.front.fields,
      ...result.back.fields,
    ]) {
      final name = field.name.toLowerCase();
      if (name.contains('有效') ||
          name.contains('到期') ||
          name.contains('expiry') ||
          name.contains('valid')) {
        final value = field.value.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  /// One optional helper: read the printed text off a photo of the card.
  /// The error text carries the provider's own message so a missing vision
  /// model reads as a concrete complaint instead of "读取失败".
  Widget _buildAiActions(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    final extractBusy = _aiBusy == 'extract';
    final enabled = _hasPhoto && _aiBusy == null;
    return MGlassCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.cardScanAiSection,
            style: context.theme.typography.labelMedium.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: enabled ? _aiExtract : null,
            icon: extractBusy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(LucideIcons.sparkles, size: 18),
            label: Text(l10n.cardScanExtractAction),
          ),
          const SizedBox(height: 6),
          Text(
            _hasPhoto ? l10n.cardScanSplitHint : l10n.cardScanNeedPhoto,
            style: context.theme.typography.labelSmall.onSurfaceVariant,
          ),
          if (_aiError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _aiError!,
                style: context.theme.typography.labelSmall.onSurfaceVariant
                    .copyWith(color: colors.error),
              ),
            ),
        ],
      ),
    );
  }

  List<CardField> _collectFields() => [
    for (final draft in _extraFields)
      CardField(
        name: draft.nameCtrl.text.trim(),
        value: draft.valueCtrl.text.trim(),
      ),
  ].where((field) => !field.isEmpty).toList();

  Future<void> _pickDate({required bool start}) async {
    final now = DateTime.now();
    final current = DateTime.tryParse(start ? _expiryStart : _expiryEnd);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(now.year - 20),
      lastDate: DateTime(now.year + 40),
      helpText: start
          ? context.l10n.app.cardPackExpiryStart
          : context.l10n.app.cardPackExpiryEnd,
    );
    if (picked == null) return;
    final text =
        '${picked.year.toString().padLeft(4, '0')}-'
        '${picked.month.toString().padLeft(2, '0')}-'
        '${picked.day.toString().padLeft(2, '0')}';
    setState(() {
      if (start) {
        _expiryStart = text;
      } else {
        _expiryEnd = text;
      }
    });
  }

  void _save() {
    final store = CardPackStore.instance;
    final existing = widget.entry;
    if (existing == null) {
      store.insert(
        title: _title.text.trim(),
        number: _number.text.trim(),
        expiry: _legacyExpiry,
        expiryMode: _expiryMode,
        expiryStart: _expiryStart,
        expiryEnd: _expiryEnd,
        note: _note.text.trim(),
        fields: _collectFields(),
        frontPath: _front,
        backPath: _back,
        displayOrientation: _orientation,
        frontOcr: _frontOcr,
        backOcr: _backOcr,
        frontScan: _frontScan,
        backScan: _backScan,
        combined: _combined,
      );
    } else {
      store.update(
        existing.copyWith(
          title: _title.text.trim(),
          number: _number.text.trim(),
          expiry: _legacyExpiry,
          expiryMode: _expiryMode,
          expiryStart: _expiryStart,
          expiryEnd: _expiryEnd,
          note: _note.text.trim(),
          fields: _collectFields(),
          frontPath: _front,
          backPath: _back,
          displayOrientation: _orientation,
          frontOcr: _frontOcr,
          backOcr: _backOcr,
          frontScan: _frontScan,
          backScan: _backScan,
          combined: _combined,
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.entry == null ? l10n.cardPackAdd : l10n.cardPackEdit,
        ),
        actions: [TextButton(onPressed: _save, child: Text(l10n.cardPackSave))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(
            children: [
              Expanded(
                child: _PhotoSlot(
                  label: l10n.cardPackFront,
                  path: _front,
                  onPick: () => _pick(front: true),
                  onShoot: () => _shoot(front: true),
                  onClear: () => setState(() => _front = ''),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _PhotoSlot(
                  label: l10n.cardPackBack,
                  path: _back,
                  onPick: () => _pick(front: false),
                  onShoot: () => _shoot(front: false),
                  onClear: () => setState(() => _back = ''),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildAiActions(context),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              l10n.cardPackDisplayOrientation,
              style: context.theme.typography.labelMedium.onSurfaceVariant,
            ),
          ),
          MSegmentGroup(
            height: 38,
            children: [
              MSegment(
                selected: _orientation == cardOrientAuto,
                onTap: () => setState(() => _orientation = cardOrientAuto),
                semanticLabel: l10n.cardOrientAuto,
                child: Text(l10n.cardOrientAuto),
              ),
              MSegment(
                selected: _orientation == cardOrientLandscape,
                onTap: () => setState(() => _orientation = cardOrientLandscape),
                semanticLabel: l10n.cardOrientLandscape,
                child: Text(l10n.cardOrientLandscape),
              ),
              MSegment(
                selected: _orientation == cardOrientPortrait,
                onTap: () => setState(() => _orientation = cardOrientPortrait),
                semanticLabel: l10n.cardOrientPortrait,
                child: Text(l10n.cardOrientPortrait),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2, bottom: 4),
            child: Text(
              l10n.cardPackDisplayOrientationHint,
              style: context.theme.typography.labelSmall.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _Input(label: l10n.cardPackTitleField, controller: _title),
          _Input(label: l10n.cardPackNumberField, controller: _number),
          _ExpiryEditor(
            mode: _expiryMode,
            start: _expiryStart,
            end: _expiryEnd,
            legacy: _legacyExpiry,
            onModeChanged: (mode) => setState(() => _expiryMode = mode),
            onPick: _pickDate,
            onClear: (start) => setState(() {
              if (start) {
                _expiryStart = '';
              } else {
                _expiryEnd = '';
              }
            }),
          ),
          _Input(label: l10n.cardPackNoteField, controller: _note, maxLines: 3),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              l10n.cardPackExtraFields,
              style: context.theme.typography.labelLarge.onSurfaceVariant,
            ),
          ),
          for (var index = 0; index < _extraFields.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _extraFields[index].nameCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.cardPackFieldName,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _extraFields[index].valueCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.cardPackFieldValue,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        setState(() => _extraFields.removeAt(index).dispose()),
                    icon: const Icon(LucideIcons.minus, size: 18),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _extraFields.add(_DraftField())),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(l10n.cardPackAddField),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({
    required this.label,
    required this.path,
    required this.onPick,
    required this.onShoot,
    required this.onClear,
  });

  final String label;
  final String path;
  final VoidCallback onPick;
  final VoidCallback onShoot;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return MGlassCard(
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1.58,
            child: path.isEmpty
                ? Center(
                    child: Icon(
                      LucideIcons.imagePlus,
                      color: colors.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                  )
                : Image.file(File(path), fit: BoxFit.cover),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: context.theme.typography.labelSmall.onSurfaceVariant,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onShoot,
                  icon: const Icon(LucideIcons.camera, size: 18),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onPick,
                  icon: const Icon(LucideIcons.images, size: 18),
                ),
                if (path.isNotEmpty)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: onClear,
                    icon: const Icon(LucideIcons.x, size: 18),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Input extends StatelessWidget {
  const _Input({
    required this.label,
    required this.controller,
    this.maxLines = 1,
  });

  final String label;
  final TextEditingController controller;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({
    required this.record,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final CardRecord record;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    final filled = record.fields
        .where((f) => f.name.trim().isNotEmpty || f.value.trim().isNotEmpty)
        .toList();
    return _SelectableFrame(
      selecting: selecting,
      selected: selected,
      radius: MuiRadius.lg,
      child: MGlassCard(
        onTap: onTap,
        onLongPress: onLongPress,
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.notebookPen,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    record.title.isEmpty ? l10n.cardPackUntitled : record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.theme.typography.titleSmall.onSurface,
                  ),
                ),
                if (record.group.isNotEmpty) _GroupPill(label: record.group),
                IconButton(
                  onPressed: () =>
                      copyToClipboard(context, recordToText(record)),
                  visualDensity: VisualDensity.compact,
                  tooltip: l10n.cardPackCopyAll,
                  icon: Icon(
                    LucideIcons.copy,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            for (final field in filled.take(3))
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 76,
                      child: Text(
                        field.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context
                            .theme
                            .typography
                            .labelSmall
                            .onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        field.value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.theme.typography.bodySmall.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class RecordDetailPage extends StatefulWidget {
  const RecordDetailPage({super.key, required this.record});

  final CardRecord record;

  @override
  State<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends State<RecordDetailPage> {
  late CardRecord _record = widget.record;

  void _reload() {
    final fresh = CardPackStore.instance
        .records()
        .where((r) => r.id == _record.id)
        .toList();
    if (fresh.isEmpty) return;
    setState(() => _record = fresh.first);
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RecordEditPage(record: _record)),
    );
    if (saved ?? false) _reload();
  }

  Future<void> _delete() async {
    final l10n = context.l10n.app;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cardPackDelete),
        content: Text(l10n.cardPackRecordDeleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.common.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.cardPackDelete),
          ),
        ],
      ),
    );
    if (!(ok ?? false)) return;
    CardPackStore.instance.deleteRecord(_record);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _copyAll(List<CardField> fields) async {
    final text = [
      for (final field in fields)
        field.name.isEmpty ? field.value : '${field.name}：${field.value}',
    ].join('\n');
    await copyToClipboard(context, text);
  }

  Future<void> _copyOne(CardField field) =>
      copyToClipboard(context, field.value);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final filled = _record.fields
        .where((f) => f.name.trim().isNotEmpty || f.value.trim().isNotEmpty)
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _record.title.isEmpty ? l10n.cardPackUntitled : _record.title,
        ),
        actions: [
          IconButton(
            onPressed: () => _copyAll(filled),
            icon: const Icon(LucideIcons.copy),
            tooltip: l10n.cardPackCopyAll,
          ),
          IconButton(
            onPressed: _edit,
            icon: const Icon(LucideIcons.pencilLine),
            tooltip: l10n.cardPackEdit,
          ),
          IconButton(
            onPressed: _delete,
            icon: const Icon(LucideIcons.trash2),
            tooltip: l10n.cardPackDelete,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_record.group.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _GroupPill(label: _record.group),
              ),
            ),
          if (filled.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l10n.cardPackRecordEmptyHint,
                style: context.theme.typography.bodyMedium.onSurfaceVariant,
              ),
            )
          else
            MGlassCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final field in filled)
                    _CopyFieldRow(
                      label: field.name,
                      value: field.value,
                      onCopy: () => _copyOne(field),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class RecordEditPage extends StatefulWidget {
  const RecordEditPage({super.key, this.record});

  final CardRecord? record;

  @override
  State<RecordEditPage> createState() => _RecordEditPageState();
}

class _RecordEditPageState extends State<RecordEditPage> {
  late final TextEditingController _title = TextEditingController(
    text: widget.record?.title ?? '',
  );
  late String _group = widget.record?.group ?? '';
  late final List<_DraftField> _fields = [
    for (final field in widget.record?.fields ?? const <CardField>[])
      _DraftField(name: field.name, value: field.value),
    if ((widget.record?.fields ?? const []).isEmpty) ...[
      _DraftField(),
      _DraftField(),
    ],
  ];

  @override
  void dispose() {
    _title.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _addField() {
    setState(() => _fields.add(_DraftField()));
  }

  void _removeField(int index) {
    setState(() {
      _fields.removeAt(index).dispose();
    });
  }

  void _save() {
    final fields = [
      for (final draft in _fields)
        CardField(
          name: draft.nameCtrl.text.trim(),
          value: draft.valueCtrl.text.trim(),
        ),
    ].where((f) => !f.isEmpty).toList();
    final store = CardPackStore.instance;
    final existing = widget.record;
    if (existing == null) {
      store.insertRecord(
        title: _title.text.trim(),
        group: _group.trim(),
        fields: fields,
      );
    } else {
      store.updateRecord(
        existing.copyWith(
          title: _title.text.trim(),
          group: _group.trim(),
          fields: fields,
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.record == null
              ? l10n.cardPackRecordNew
              : l10n.cardPackRecordEdit,
        ),
        actions: [TextButton(onPressed: _save, child: Text(l10n.cardPackSave))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _Input(label: l10n.cardPackTitleField, controller: _title),
          _GroupField(
            value: _group,
            onChanged: (value) => setState(() => _group = value),
          ),
          for (var index = 0; index < _fields.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _fields[index].nameCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.cardPackFieldName,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _fields[index].valueCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.cardPackFieldValue,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => _removeField(index),
                    icon: const Icon(LucideIcons.minus, size: 18),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _addField,
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(l10n.cardPackAddField),
            ),
          ),
        ],
      ),
    );
  }
}

class _DraftField {
  _DraftField({String name = '', String value = ''})
    : nameCtrl = TextEditingController(text: name),
      valueCtrl = TextEditingController(text: value);

  final TextEditingController nameCtrl;
  final TextEditingController valueCtrl;

  void dispose() {
    nameCtrl.dispose();
    valueCtrl.dispose();
  }
}

/// Copies [text] and confirms it, so a half-finished paste never happens.
Future<void> copyToClipboard(BuildContext context, String text) async {
  if (text.trim().isEmpty) return;
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(context.l10n.app.cardPackCopied),
      duration: const Duration(seconds: 2),
    ),
  );
}

/// What a card turns into on the clipboard: labelled lines, blank ones skipped.
String cardToText(CardEntry card) {
  return [
    if (card.title.trim().isNotEmpty) card.title.trim(),
    if (card.subtitle.trim().isNotEmpty) card.subtitle.trim(),
    if (card.issuer.trim().isNotEmpty) card.issuer.trim(),
    if (card.holderName.trim().isNotEmpty) card.holderName.trim(),
    if (card.number.trim().isNotEmpty) card.number.trim(),
    if (card.expiry.trim().isNotEmpty) card.expiry.trim(),
    if (card.barcode.trim().isNotEmpty) card.barcode.trim(),
    if (card.note.trim().isNotEmpty) card.note.trim(),
  ].join('\n');
}

/// What a record turns into on the clipboard: "label：value" lines.
String recordToText(CardRecord record) => [
  if (record.title.trim().isNotEmpty) record.title.trim(),
  for (final field in record.fields)
    if (!field.isEmpty)
      field.name.trim().isEmpty
          ? field.value.trim()
          : '${field.name.trim()}：${field.value.trim()}',
].join('\n');

class _GroupPill extends StatelessWidget {
  const _GroupPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.surfaceContainerHigh,
        shape: StadiumBorder(
          side: BorderSide(color: colors.onSurface.withValues(alpha: 0.08)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.folder, size: 13, color: colors.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              label,
              style: context.theme.typography.labelMedium.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _CopyFieldRow extends StatelessWidget {
  const _CopyFieldRow({
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 5),
              child: Text(
                label,
                style: context.theme.typography.labelSmall.onSurfaceVariant,
              ),
            ),
          _CopyValue(value: value, onCopy: onCopy, maxLines: 6),
        ],
      ),
    );
  }
}

/// Folder-style group picker: keep it ungrouped, reuse one, or make a new one.
class _GroupField extends StatelessWidget {
  const _GroupField({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkWell(
        borderRadius: MuiRadius.md,
        onTap: () async {
          final picked = await MSheet.show<String>(
            context,
            builder: (_) => _GroupPickerSheet(selected: value),
          );
          if (picked != null) onChanged(picked);
        },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: l10n.cardPackGroup,
            border: const OutlineInputBorder(),
            isDense: true,
            suffixIcon: const Icon(LucideIcons.chevronDown, size: 18),
          ),
          child: Row(
            children: [
              Icon(
                value.isEmpty ? LucideIcons.inbox : LucideIcons.folder,
                size: 15,
                color: context.theme.colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(value.isEmpty ? l10n.cardPackGroupNone : value),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupPickerSheet extends StatefulWidget {
  const _GroupPickerSheet({required this.selected});

  final String selected;

  @override
  State<_GroupPickerSheet> createState() => _GroupPickerSheetState();
}

class _GroupPickerSheetState extends State<_GroupPickerSheet> {
  final _controller = TextEditingController();
  bool _creating = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _create() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final groups = CardPackStore.instance.recordGroups();
    final colors = context.theme.colors;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                l10n.cardPackGroupPick,
                style: context.theme.typography.titleLarge.onSurface,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    leading: const Icon(LucideIcons.inbox),
                    title: Text(l10n.cardPackGroupNone),
                    trailing: widget.selected.isEmpty
                        ? Icon(LucideIcons.check, color: colors.primary)
                        : null,
                    onTap: () => Navigator.of(context).pop(''),
                  ),
                  for (final group in groups)
                    ListTile(
                      leading: const Icon(LucideIcons.folder),
                      title: Text(group),
                      trailing: widget.selected == group
                          ? Icon(LucideIcons.check, color: colors.primary)
                          : null,
                      onTap: () => Navigator.of(context).pop(group),
                    ),
                  if (_creating)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              autofocus: true,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _create(),
                              decoration: InputDecoration(
                                hintText: l10n.cardPackGroupNewHint,
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: _create,
                            child: Text(l10n.cardPackGroupCreate),
                          ),
                        ],
                      ),
                    )
                  else
                    ListTile(
                      leading: const Icon(LucideIcons.folderPlus),
                      title: Text(l10n.cardPackGroupNew),
                      onTap: () => setState(() => _creating = true),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Expiry control: no expiry, a single end date, or a start–end range \u2014 picked
/// from a calendar instead of typed, so the value is always a real date.
class _ExpiryEditor extends StatelessWidget {
  const _ExpiryEditor({
    required this.mode,
    required this.start,
    required this.end,
    required this.legacy,
    required this.onModeChanged,
    required this.onPick,
    required this.onClear,
  });

  final String mode;
  final String start;
  final String end;
  final String legacy;
  final ValueChanged<String> onModeChanged;
  final Future<void> Function({required bool start}) onPick;
  final ValueChanged<bool> onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              l10n.cardPackExpiryField,
              style: context.theme.typography.labelMedium.onSurfaceVariant,
            ),
          ),
          MSegmentGroup(
            height: 38,
            children: [
              MSegment(
                selected: mode == cardExpiryNone,
                onTap: () => onModeChanged(cardExpiryNone),
                semanticLabel: l10n.cardPackExpiryNone,
                child: Text(l10n.cardPackExpiryNone),
              ),
              MSegment(
                selected: mode == cardExpiryUntil,
                onTap: () => onModeChanged(cardExpiryUntil),
                semanticLabel: l10n.cardPackExpiryUntil,
                child: Text(l10n.cardPackExpiryUntil),
              ),
              MSegment(
                selected: mode == cardExpiryRange,
                onTap: () => onModeChanged(cardExpiryRange),
                semanticLabel: l10n.cardPackExpiryRange,
                child: Text(l10n.cardPackExpiryRange),
              ),
            ],
          ),
          if (mode != cardExpiryNone) ...[
            const SizedBox(height: 10),
            if (mode == cardExpiryRange)
              _DateRow(
                label: l10n.cardPackExpiryStart,
                value: start,
                onTap: () => onPick(start: true),
                onClear: () => onClear(true),
              ),
            if (mode == cardExpiryRange) const SizedBox(height: 8),
            _DateRow(
              label: mode == cardExpiryRange
                  ? l10n.cardPackExpiryEnd
                  : l10n.cardPackExpiryField,
              value: end,
              onTap: () => onPick(start: false),
              onClear: () => onClear(false),
            ),
          ],
          if (mode == cardExpiryNone && legacy.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 2),
              child: Text(
                l10n.cardPackExpiryLegacyHint(value: legacy.trim()),
                style: context.theme.typography.labelSmall.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({
    required this.label,
    required this.value,
    required this.onTap,
    required this.onClear,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    return InkWell(
      borderRadius: MuiRadius.md,
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
          prefixIcon: const Icon(LucideIcons.calendarDays, size: 18),
          suffixIcon: value.isEmpty
              ? null
              : IconButton(
                  onPressed: onClear,
                  icon: const Icon(LucideIcons.x, size: 16),
                  tooltip: context.l10n.app.cardPackPickDate,
                ),
        ),
        child: Text(
          value.isEmpty ? l10n.cardPackPickDate : value,
          style: value.isEmpty
              ? context.theme.typography.bodyMedium.onSurface.copyWith(
                  color: colors.onSurfaceVariant,
                )
              : context.theme.typography.bodyMedium.onSurface,
        ),
      ),
    );
  }
}

/// Paste a wall of text, let the model split it into records, then confirm.
class TextImportSheet extends StatefulWidget {
  const TextImportSheet({super.key});

  @override
  State<TextImportSheet> createState() => _TextImportSheetState();
}

class _TextImportSheetState extends State<TextImportSheet> {
  final _controller = TextEditingController();
  List<ImportedRecord>? _drafts;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _parse() async {
    final l10n = context.l10n.app;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final drafts = await CardPackImporter.parse(
        _controller.text,
        existingGroups: CardPackStore.instance.recordGroups(),
      );
      if (!mounted) return;
      setState(() => _drafts = drafts);
      if (drafts.isEmpty) _error = l10n.cardPackImportNothing;
    } on ImportParseException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.reason == 'notConfigured'
            ? l10n.cardPackNoModel
            : l10n.cardPackImportFailed;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _import() {
    final drafts = _drafts ?? const <ImportedRecord>[];
    final chosen = drafts.where((d) => d.selected).toList();
    for (final draft in chosen) {
      CardPackStore.instance.insertRecord(
        title: draft.title,
        group: draft.group,
        fields: draft.fields,
      );
    }
    Navigator.of(context).pop(chosen.length);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final drafts = _drafts;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.cardPackImportTitle,
              style: context.theme.typography.titleLarge.onSurface,
            ),
            const SizedBox(height: 6),
            Text(
              l10n.cardPackImportHint,
              style: context.theme.typography.bodySmall.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            if (drafts == null) ...[
              TextField(
                controller: _controller,
                maxLines: 8,
                minLines: 5,
                decoration: InputDecoration(
                  hintText: l10n.cardPackImportPlaceholder,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: context.theme.typography.labelMedium.onSurface
                        .copyWith(color: context.theme.colors.error),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _parse,
                child: _busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.cardPackImportParse),
              ),
            ] else ...[
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: drafts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final draft = drafts[index];
                    return MGlassCard(
                      padding: const EdgeInsets.fromLTRB(8, 6, 12, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Checkbox(
                            value: draft.selected,
                            onChanged: (value) =>
                                setState(() => draft.selected = value ?? false),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        draft.title.isEmpty
                                            ? l10n.cardPackUntitled
                                            : draft.title,
                                        style: context
                                            .theme
                                            .typography
                                            .titleSmall
                                            .onSurface,
                                      ),
                                    ),
                                    if (draft.group.isNotEmpty)
                                      _GroupPill(label: draft.group),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                for (final field in draft.fields.take(3))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      '${field.name}：${field.value}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context
                                          .theme
                                          .typography
                                          .labelSmall
                                          .onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _drafts = null;
                      _error = null;
                    }),
                    child: Text(l10n.cardPackImportAgain),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _import,
                    child: Text(
                      l10n.cardPackImportConfirm(
                        count: drafts.where((d) => d.selected).length,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact record line: title, group, and the first couple of values, with a
/// copy button \u2014 the dense view for people with a lot of records.
class _RecordRow extends StatelessWidget {
  const _RecordRow({
    required this.record,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final CardRecord record;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final preview = record.fields.take(2).toList();
    return _SelectableFrame(
      selecting: selecting,
      selected: selected,
      radius: MuiRadius.md,
      child: MInkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: MuiRadius.md,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: MuiRadius.md,
            border: Border.all(
              color: selected
                  ? colors.primary
                  : colors.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            record.title.isEmpty
                                ? context.l10n.app.cardPackUntitled
                                : record.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                context.theme.typography.titleSmall.onSurface,
                          ),
                        ),
                        if (record.group.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          _GroupPill(label: record.group),
                        ],
                      ],
                    ),
                    if (preview.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          preview
                              .map((f) => '${f.name}：${f.value}')
                              .join('   '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context
                              .theme
                              .typography
                              .labelSmall
                              .onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => copyToClipboard(context, recordToText(record)),
                icon: const Icon(LucideIcons.copy, size: 16),
                color: colors.onSurfaceVariant,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
