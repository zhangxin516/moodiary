import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/cardpack/card_face_reader.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_importer.dart';
import 'package:moodiary_mobile/app/cardpack/card_pack_store.dart';
import 'package:moodiary_picker/moodiary_picker.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

/// The card pack: what you carry, kept as photos plus the few fields worth
/// typing. It is a collection of its own — nothing here touches the diary.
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

  /// Empty means "every group".
  String _group = '';

  /// 1 = one wide card per row, 2 = bank-card tiles side by side.
  int _columns = MoodiaryKVs.cardPackColumns.get() ?? 2;

  final _pageController = PageController();

  /// Records: compact rows (true) or the full cards (false).
  bool _compact = MoodiaryKVs.cardPackRecordCompact.get() ?? false;

  /// 0 = last modified, 1 = created, 2 = title.
  int _sort = MoodiaryKVs.cardPackSort.get() ?? 0;

  void _goTo(int index) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    setState(() => _tab = index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    reload();
  }

  void reload() {
    setState(() {
      _cards = CardPackStore.instance.all(sort: _sort);
      _records = CardPackStore.instance.records(sort: _sort);
    });
  }

  /// The dock's trailing button creates whatever the visible tab collects.
  Future<void> openEditor() => _tab == 0 ? openCardEditor() : openRecordEditor();

  Future<void> openCardEditor([CardEntry? entry]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CardEditPage(entry: entry)),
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
    final visible = _group.isEmpty
        ? _records
        : _records.where((r) => r.group == _group).toList();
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
    return [
      if (groups.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          sliver: SliverToBoxAdapter(
            child: SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: groups.length + 2,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  if (index == groups.length + 1) {
                    return ActionChip(
                      avatar: const Icon(LucideIcons.ellipsis, size: 16),
                      label: Text(l10n.cardPackAllGroups),
                      onPressed: _pickGroup,
                      visualDensity: VisualDensity.compact,
                    );
                  }
                  final value = index == 0 ? '' : groups[index - 1];
                  final selected = _group == value;
                  return GestureDetector(
                    // Long press any group chip to drag the order around.
                    onLongPress: index == 0 ? null : _reorderGroups,
                    child: ChoiceChip(
                      selected: selected,
                      label: Text(value.isEmpty ? l10n.cardPackAll : value),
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
          separatorBuilder: (_, _) =>
              SizedBox(height: _compact ? 6 : 10),
          itemBuilder: (context, index) {
            final record = visible[index];
            if (_compact) {
              return _RecordRow(
                record: record,
                onTap: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => RecordDetailPage(record: record),
                    ),
                  );
                  reload();
                },
              );
            }
            return _RecordTile(
              record: record,
              onTap: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => RecordDetailPage(record: record),
                  ),
                );
                reload();
              },
            );
          },
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    final count = _tab == 0 ? _cards.length : _records.length;
    return Scaffold(
      backgroundColor: colors.surface,
      // Same AppBar shell as the diary tab, so the two pages sit on one line.
      appBar: AppBar(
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
          // Same sync control as the diary tab: the card pack rides along in
          // the same backup archive, so syncing here means the same thing.
          const SyncStatusButton(),
          IconButton(
            onPressed: () async {
              final imported = await showModalBottomSheet<int>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => const TextImportSheet(),
              );
              if ((imported ?? 0) > 0) reload();
            },
            icon: const Icon(LucideIcons.clipboardPaste),
            tooltip: l10n.cardPackImportTitle,
          ),
          // The control follows the tab: cards get single/double column,
          // records get compact/full.
          if (_tab == 0)
            IconButton(
              onPressed: () {
                final next = _columns == 2 ? 1 : 2;
                MoodiaryKVs.cardPackColumns.set(next);
                setState(() => _columns = next);
              },
              icon: Icon(
                _columns == 2 ? LucideIcons.rows3 : LucideIcons.layoutGrid,
              ),
              tooltip: _columns == 2
                  ? l10n.cardPackSingleColumn
                  : l10n.cardPackDoubleColumn,
            )
          else
            IconButton(
              onPressed: () {
                final next = !_compact;
                MoodiaryKVs.cardPackRecordCompact.set(next);
                setState(() => _compact = next);
              },
              icon: Icon(
                _compact ? LucideIcons.textAlignStart : LucideIcons.rows3,
              ),
              tooltip: _compact
                  ? l10n.cardPackRecordFull
                  : l10n.cardPackRecordCompact,
            ),
          IconButton(
            onPressed: _pickSort,
            icon: const Icon(LucideIcons.arrowUpWideNarrow),
            tooltip: l10n.cardPackSort,
          ),
          IconButton(
            onPressed: () => openEditor(),
            icon: const Icon(LucideIcons.plus),
            tooltip: l10n.cardPackAdd,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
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
          Expanded(
            // A PageView gives a real drag: the old hand-rolled
            // onHorizontalDragEnd lost the gesture to the vertical scroll.
            child: PageView(
              controller: _pageController,
              onPageChanged: (index) => setState(() => _tab = index),
              children: [
                CustomScrollView(slivers: _cardSlivers()),
                CustomScrollView(slivers: _recordSlivers()),
              ],
            ),
          ),
        ],
      ),
    );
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

  void _saveGroupOrder(List<String> names) {
    MoodiaryKVs.cardPackGroupOrder.set(jsonEncode(names));
    setState(() {});
  }

  Future<void> _reorderGroups() async {
    final l10n = context.l10n.app;
    final names = List<String>.from(_orderedGroups());
    if (names.length < 2) return;
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: 60 + names.length * 56.0,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    Text(
                      l10n.cardPackGroupOrder,
                      style: sheetContext.theme.typography.titleMedium.onSurface,
                    ),
                  ],
                ),
              ),
              Expanded(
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
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: const Icon(LucideIcons.gripVertical, size: 18),
                    ),
                    title: Text(names[index]),
                    trailing: Text(
                      '${index + 1}',
                      style: context.theme.typography.labelSmall
                          .onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != null) _saveGroupOrder(result);
  }

  Future<void> _pickGroup() async {
    final l10n = context.l10n.app;
    final groups = CardPackStore.instance.recordGroups();
    final picked = await MSheet.picker<String>(
      context,
      title: l10n.cardPackAllGroups,
      options: [
        MSheetOption(
          value: '',
          label: l10n.cardPackAll,
          icon: LucideIcons.inbox,
        ),
        for (final group in groups)
          MSheetOption(
            value: group,
            label: group,
            icon: LucideIcons.folder,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() => _group = picked);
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

  List<Widget> _cardSlivers() {
    final l10n = context.l10n.app;
    if (_cards.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Empty(
            icon: LucideIcons.walletMinimal,
            text: l10n.cardPackEmpty,
            action: l10n.cardPackAdd,
            onAdd: () => openCardEditor(),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            // Photo is 1.586:1; the caption below it sets the rest.
            childAspectRatio: _columns == 1 ? 1.22 : 0.96,
          ),
          delegate: SliverChildBuilderDelegate((context, index) {
            final card = _cards[index];
            return _CardTile(
              card: card,
              wide: _columns == 1,
              onTap: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => CardDetailPage(card: card),
                  ),
                );
                reload();
              },
            );
          }, childCount: _cards.length),
        ),
      ),
    ];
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

class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.onTap,
    this.wide = false,
  });

  final CardEntry card;
  final VoidCallback onTap;

  /// One column: the card gets the full width and a bank-card shape.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return MGlassCard(
      onTap: onTap,
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            // 1.586:1 is the shape of a real bank/membership card.
            aspectRatio: 1.586,
            child: ClipRRect(
              borderRadius: MuiRadius.md,
              child: card.frontPath.isNotEmpty
                  ? Image.file(
                      File(card.frontPath),
                      fit: BoxFit.cover,
                      cacheWidth: 600,
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colors.surfaceContainerHighest,
                            colors.surfaceContainerLow,
                          ],
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          LucideIcons.creditCard,
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.45,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            card.title.isEmpty ? context.l10n.app.cardPackUntitled : card.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.theme.typography.titleSmall.onSurface,
          ),
          if (card.hasNumber || card.expiryLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                [
                  if (card.hasNumber) card.number,
                  if (card.expiryLabel.isNotEmpty) card.expiryLabel,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.theme.typography.labelSmall.onSurface.copyWith(
                  color: card.isExpired
                      ? colors.error
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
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

  List<CardEntry> _fresh() => CardPackStore.instance.all();

  void _reload() {
    final updated = _fresh().where((e) => e.id == _card.id).toList();
    if (updated.isEmpty) return;
    setState(() => _card = updated.first);
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CardEditPage(entry: _card)),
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
          if (_card.frontPath.isNotEmpty) ...[
            _Photo(path: _card.frontPath, label: l10n.cardPackFront),
            const SizedBox(height: 12),
          ],
          if (_card.backPath.isNotEmpty) ...[
            _Photo(path: _card.backPath, label: l10n.cardPackBack),
            const SizedBox(height: 12),
          ],
          if (!_card.hasPhoto)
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

class _Photo extends StatelessWidget {
  const _Photo({required this.path, required this.label});

  final String path;
  final String label;

  @override
  Widget build(BuildContext context) {
    return MGlassCard(
      clipBehavior: Clip.antiAlias,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1.58,
            child: Image.file(File(path), fit: BoxFit.cover),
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
                  style: context.theme.typography.bodyMedium.onSurface
                      .copyWith(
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
  const CardEditPage({super.key, this.entry});

  final CardEntry? entry;

  @override
  State<CardEditPage> createState() => _CardEditPageState();
}

class _CardEditPageState extends State<CardEditPage> {
  late final _title = TextEditingController(text: widget.entry?.title ?? '');
  late final _number = TextEditingController(text: widget.entry?.number ?? '');
  late final _note = TextEditingController(text: widget.entry?.note ?? '');
  late String _front = widget.entry?.frontPath ?? '';
  late String _back = widget.entry?.backPath ?? '';
  late String _expiryMode = widget.entry?.expiryMode ?? cardExpiryNone;
  late String _expiryStart = widget.entry?.expiryStart ?? '';
  late String _expiryEnd = widget.entry?.expiryEnd ?? '';
  /// Legacy free text, only shown when the card predates the date pickers.
  late String _legacyExpiry = widget.entry?.expiry ?? '';
  late final List<_DraftField> _extraFields = [
    for (final field in widget.entry?.fields ?? const <CardField>[])
      _DraftField(name: field.name, value: field.value),
  ];
  bool _reading = false;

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

  Future<void> _readFace() async {
    if (_front.isEmpty) return;
    final l10n = context.l10n.app;
    setState(() => _reading = true);
    try {
      final fields = await CardFaceReader.read(_front);
      if (!mounted) return;
      setState(() {
        // Only fill what is still blank: a typed value always wins.
        if (_title.text.trim().isEmpty) _title.text = fields.title;
        if (_number.text.trim().isEmpty) _number.text = fields.number;
        if (_legacyExpiry.trim().isEmpty) _legacyExpiry = fields.expiry;
        if (_note.text.trim().isEmpty) _note.text = fields.note;
      });
      if (fields.isEmpty) _toast(l10n.cardPackReadNothing);
    } on CardFaceException catch (e) {
      if (!mounted) return;
      _toast(
        e.reason == 'notConfigured'
            ? l10n.cardPackNoModel
            : l10n.cardPackReadFailed,
      );
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
        actions: [
          if (_front.isNotEmpty)
            IconButton(
              onPressed: _reading ? null : _readFace,
              tooltip: l10n.cardPackRead,
              icon: _reading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.sparkles),
            ),
          TextButton(
            onPressed: _save,
            child: Text(l10n.cardPackSave),
          ),
        ],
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
          const SizedBox(height: 18),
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
          _Input(
            label: l10n.cardPackNoteField,
            controller: _note,
            maxLines: 3,
          ),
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
                    onPressed: () => setState(
                      () => _extraFields.removeAt(index).dispose(),
                    ),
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
  const _RecordTile({required this.record, required this.onTap});

  final CardRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.app;
    final colors = context.theme.colors;
    final filled = record.fields
        .where((f) => f.name.trim().isNotEmpty || f.value.trim().isNotEmpty)
        .toList();
    return MGlassCard(
      onTap: onTap,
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
                  record.title.isEmpty
                      ? l10n.cardPackUntitled
                      : record.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.titleSmall.onSurface,
                ),
              ),
              if (record.group.isNotEmpty) _GroupPill(label: record.group),
              IconButton(
                onPressed: () => copyToClipboard(context, recordToText(record)),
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
                      style: context.theme.typography.labelSmall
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
        CardField(name: draft.nameCtrl.text.trim(), value: draft.valueCtrl.text.trim()),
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
        actions: [
          TextButton(onPressed: _save, child: Text(l10n.cardPackSave)),
        ],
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
    if (card.number.trim().isNotEmpty) card.number.trim(),
    if (card.expiry.trim().isNotEmpty) card.expiry.trim(),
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
          side: BorderSide(
            color: colors.onSurface.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.folder,
              size: 13,
              color: colors.onSurfaceVariant,
            ),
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
          final picked = await showModalBottomSheet<String>(
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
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
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                l10n.cardPackGroupPick,
                style: context.theme.typography.titleMedium.onSurface,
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

/// Expiry control: no expiry, a single end date, or a start–end range — picked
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
          left: 16,
          right: 16,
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
                    style: context.theme.typography.labelMedium.onSurface.copyWith(
                      color: context.theme.colors.error,
                    ),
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
                            onChanged: (value) => setState(
                              () => draft.selected = value ?? false,
                            ),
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
/// copy button — the dense view for people with a lot of records.
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record, required this.onTap});

  final CardRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final preview = record.fields.take(2).toList();
    return MInkWell(
      onTap: onTap,
      borderRadius: MuiRadius.md,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: MuiRadius.md,
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.6),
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
                          style: context.theme.typography.titleSmall.onSurface,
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
    );
  }
}
