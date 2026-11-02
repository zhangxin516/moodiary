import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/moodiary_diary.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

class _DiaryListView extends ConsumerStatefulWidget {
  final VoidCallback? onOpenDrawer;

  const _DiaryListView({this.onOpenDrawer});

  @override
  ConsumerState<_DiaryListView> createState() => _DiaryListViewState();
}

class _DiaryListViewState extends ConsumerState<_DiaryListView> {
  final _scroll = ScrollController();
  bool _showBackToTop = false;

  static const double _backToTopAfter = 520;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > _backToTopAfter;
    if (show != _showBackToTop) setState(() => _showBackToTop = show);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _backToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }
  Widget _buildDiaryView(DiaryFilter filter) {
    return ValueListenableBuilder(
      valueListenable: MoodiaryKVs.homeViewMode.getNotifier(),
      builder: (context, viewMode, _) {
        return ValueListenableBuilder(
          valueListenable: MoodiaryKVs.homeSortMode.getNotifier(),
          builder: (context, sortMode, _) {
            final viewModeType = ViewModeType.getType(viewMode);
            final sort = DiarySort.getType(sortMode);
            return AnimatedSwitcher(
              duration: Durations.short3,
              child: KeyedSubtree(
                key: ValueKey('$viewMode-$sortMode-$filter'),
                child: switch (viewModeType) {
                  .timeline => DiaryTimelineView(filter: filter, sort: sort),
                  .feed => DiaryFeedView(filter: filter, sort: sort),
                },
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(diarySelectionProvider);
    final selecting = selection.isNotEmpty;
    final filter = ref.watch(homeDiaryFilterProvider);

    // Keep editor metadata warm while the home route remains mounted.
    ref.listen(orderedPlacesProvider, (_, _) {});
    ref.listen(secretKvProvider(MoodiarySecureKVs.qweatherKey), (_, _) {});

    ref.listen(orderedCategoriesProvider, (_, next) {
      final id = ref.read(homeDiaryFilterProvider).categoryId;
      final categories = next.value;
      if (id == null || categories == null) return;
      if (!categories.any((c) => c.id == id)) {
        ref.read(homeDiaryFilterProvider.notifier).reset();
        ref.read(diarySelectionProvider.notifier).clear();
        toast.info(message: context.l10n.app.categoryDeletedReset);
      }
    });

    final body = _buildDiaryView(filter);
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(diarySelectionProvider.notifier).clear();
      },
      child: Scaffold(
        appBar: selecting
            ? _selectionAppBar(context, selection.length)
            : _normalAppBar(context, filter),
        body: PrimaryScrollController(
          controller: _scroll,
          child: Stack(
            children: [
              Positioned.fill(child: body),
              _BackToTopButton(
                visible: _showBackToTop,
                onTap: _backToTop,
              ),
              _FastScrollRail(controller: _scroll),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _selectionAppBar(BuildContext context, int count) {
    return AppBar(
      leading: IconButton(
        tooltip: context.l10n.common.cancel,
        icon: const Icon(LucideIcons.x),
        onPressed: () => ref.read(diarySelectionProvider.notifier).clear(),
      ),
      title: Text(context.l10n.app.homeSelected(count: count)),
      actions: [
        IconButton(
          tooltip: l10n.app.homeMoveTitle,
          icon: const Icon(LucideIcons.folderInput),
          onPressed: count == 0 ? null : _moveSelected,
        ),
        IconButton(
          tooltip: context.l10n.common.delete,
          icon: const Icon(LucideIcons.trash2),
          onPressed: count == 0 ? null : _deleteSelected,
        ),
      ],
    );
  }

  PreferredSizeWidget _normalAppBar(BuildContext context, DiaryFilter filter) {
    return AppBar(
      leadingWidth: 52,
      leading: ValueListenableBuilder(
        valueListenable: getIt<SyncPendingTracker>().listenable,
        builder: (context, pending, _) => IconButton(
          tooltip: context.l10n.diary.allCategories,
          onPressed: widget.onOpenDrawer,
          icon: Badge(
            isLabelVisible: pending.newCategoryIds.isNotEmpty,
            smallSize: 7,
            child: const Icon(LucideIcons.menu),
          ),
        ),
      ),
      titleSpacing: 0,
      title: _FilterTitle(filter: filter),
      actions: [
        IconButton(
          tooltip: context.l10n.diary.search,
          icon: const Icon(LucideIcons.search),
          onPressed: () => const DiarySearchRoute().push(context),
        ),
        const SyncStatusButton(),
        ValueListenableBuilder(
          valueListenable: MoodiaryKVs.homeViewMode.getNotifier(),
          builder: (context, homeViewMode, _) {
            final viewModeType = ViewModeType.getType(homeViewMode);
            return IconButton(
              tooltip: context.l10n.diary.pageViewModeButton,
              icon: Icon(switch (viewModeType) {
                .timeline => LucideIcons.gitCommitVertical,
                .feed => LucideIcons.layoutList,
              }),
              onPressed: () => ViewModeSheet.show(context),
            );
          },
        ),
      ],
    );
  }

  Future<void> _deleteSelected() async {
    final ids = ref.read(diarySelectionProvider);
    if (ids.isEmpty) return;
    final confirmed = await MAlert.confirm(
      context,
      title: l10n.app.homeDeleteTitle,
      message: l10n.app.homeDeleteMessage(count: ids.length),
      confirmLabel: l10n.common.delete,
      isDestructive: true,
    );
    if (!confirmed) return;
    final filter = ref.read(homeDiaryFilterProvider);
    final n = await ref
        .read(
          diaryControllerProvider(
            categoryId: filter.categoryId,
            uncategorized: filter.uncategorized,
          ).notifier,
        )
        .softDeleteByIds(ids);
    if (!mounted) return;
    ref.read(diarySelectionProvider.notifier).clear();
    if (n == 0) {
      toast.info(message: l10n.app.homeNothingToDelete);
    } else {
      toast.success(message: l10n.app.homeMovedToRecycle(count: n));
    }

  }

  Future<void> _moveSelected() async {
    final ids = ref.read(diarySelectionProvider);
    if (ids.isEmpty) return;
    final categories =
        ref.read(orderedCategoriesProvider).value ?? const <Category>[];
    const newCategory = '__new_category__';

    final picked = await MSheet.picker<String>(
      context,
      title: l10n.app.homeMoveTitle,
      options: [
        MSheetOption(
          value: '',
          label: l10n.diary.categoryNoCategory,
          icon: LucideIcons.inbox,
        ),
        for (final category in categories)
          MSheetOption(
            value: category.id,
            label: category.categoryName,
            icon: LucideIcons.folder,
          ),
        MSheetOption(
          value: newCategory,
          label: l10n.app.homeNewCategoryTitle,
          icon: LucideIcons.folderPlus,
        ),
      ],
    );
    if (picked == null || !mounted) return;

    String? targetId;
    var targetLabel = l10n.diary.categoryNoCategory;
    if (picked == newCategory) {
      final name = await _askCategoryName();
      if (name == null || name.isEmpty || !mounted) return;
      final category = Category.create(categoryName: name);
      await getIt<CategoryRepository>().insertACategory(category);
      targetId = category.id;
      targetLabel = name;
    } else if (picked.isNotEmpty) {
      targetId = picked;
      for (final category in categories) {
        if (category.id == picked) targetLabel = category.categoryName;
      }
    }

    if (!mounted) return;
    final confirmed = await MAlert.confirm(
      context,
      title: l10n.app.homeMoveTitle,
      message: l10n.app.homeMoveMessage(
        count: ids.length,
        category: targetLabel,
      ),
    );
    if (!confirmed || !mounted) return;

    final repository = getIt<DiaryRepository>();
    var moved = 0;
    for (final id in ids) {
      final diary = await repository.getDiaryByBusinessId(id);
      if (diary == null) continue;
      if (diary.categoryId == targetId) continue;
      await repository.updateADiary(
        newDiary: _withCategory(diary, targetId),
        index: .skip,
      );
      moved++;
    }
    if (!mounted) return;
    ref.read(diarySelectionProvider.notifier).clear();
    toast.success(
      message: l10n.app.homeMoved(count: moved, category: targetLabel),
    );
  }

  Future<String?> _askCategoryName() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.app.homeNewCategoryTitle),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(hintText: l10n.app.homeNewCategoryHint),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.common.cancel),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(l10n.app.homeMoveTitle),
          ),
        ],
      ),
    );
    controller.dispose();
    return name;
  }

  static Diary _withCategory(Diary diary, String? categoryId) => Diary(
    id: diary.id,
    categoryId: categoryId,
    title: diary.title,
    content: diary.content,
    contentText: diary.contentText,
    time: diary.time,
    lastModified: DateTime.timestamp(),
    show: diary.show,
    mood: diary.mood,
    weather: diary.weather,
    imageName: diary.imageName,
    audioName: diary.audioName,
    videoName: diary.videoName,
    fileName: diary.fileName,
    tags: diary.tags,
    placeId: diary.placeId,
    type: diary.type,
    aspect: diary.aspect,
  );
}

class _FilterTitle extends ConsumerWidget {
  final DiaryFilter filter;

  const _FilterTitle({required this.filter});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.theme.colors;
    final counts = ref.watch(categoryDiaryCountsProvider).value;
    final category = filter.categoryId == null
        ? null
        : ref.watch(categoryByIdProvider(filter.categoryId));

    final (String label, Color? dot, int? count) = switch (filter) {
      _ when filter.isAll => (context.l10n.common.appName, null, null),
      _ when filter.uncategorized => (
        context.l10n.diary.categoryNoCategory,
        null,
        counts == null
            ? null
            : counts.total -
                  counts.byCategory.values.fold<int>(0, (a, b) => a + b),
      ),
      _ => (
        category?.categoryName ?? context.l10n.common.appName,
        category == null
            ? null
            : categoryColorOf(colorValue: category.color, id: category.id),
        counts?.byCategory[filter.categoryId],
      ),
    };

    return Row(
      mainAxisSize: .min,
      children: [
        if (dot != null) ...[
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: .circle),
          ),
          const SizedBox(width: 8),
        ] else if (filter.uncategorized) ...[
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: .circle,
              border: .all(color: scheme.outline, width: 1.4),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(child: Text(label, maxLines: 1, overflow: .ellipsis)),
        if (count != null) ...[
          const SizedBox(width: 8),
          Text(
            context.l10n.diary.searchResult(count: count),
            style: context.theme.typography.labelSmall.onSurfaceVariant,
          ),
        ],
      ],
    );
  }
}

class DiaryHomePage extends StatelessWidget {
  final VoidCallback? onOpenDrawer;

  const DiaryHomePage({super.key, this.onOpenDrawer});

  @override
  Widget build(BuildContext context) {
    return _DiaryListView(onOpenDrawer: onOpenDrawer);
  }
}

/// Floating "back to top" bubble: fades in once the feed is past a screenful.
class _BackToTopButton extends StatelessWidget {
  const _BackToTopButton({required this.visible, required this.onTap});

  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Positioned(
      right: 16,
      // Clear of the dock: the shell reserves ~96 plus the system inset.
      bottom: 104 + MediaQuery.paddingOf(context).bottom,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedScale(
          scale: visible ? 1 : 0.6,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutBack,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Semantics(
              button: true,
              label: context.l10n.app.homeBackToTop,
              child: Material(
                color: colors.surfaceContainerHigh,
                elevation: 4,
                shadowColor: colors.shadow.withValues(alpha: 0.28),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onTap,
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      LucideIcons.arrowUp,
                      size: 20,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A slim drag rail on the right edge: hold and slide to jump through the feed.
class _FastScrollRail extends StatefulWidget {
  const _FastScrollRail({required this.controller});

  final ScrollController controller;

  @override
  State<_FastScrollRail> createState() => _FastScrollRailState();
}

class _FastScrollRailState extends State<_FastScrollRail> {
  double? _fraction;

  void _jumpTo(double fraction) {
    final controller = widget.controller;
    if (!controller.hasClients) return;
    final position = controller.position;
    final max = position.maxScrollExtent;
    if (max <= 0) return;
    controller.jumpTo((max * fraction).clamp(0.0, max));
  }

  void _updateFrom(double localY, double trackHeight) {
    if (trackHeight <= 0) return;
    final fraction = (localY / trackHeight).clamp(0.0, 1.0);
    setState(() => _fraction = fraction);
    _jumpTo(fraction);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final dragging = _fraction != null;
    final trackHeight = MediaQuery.sizeOf(context).height * 0.38;
    return Positioned(
      right: 0,
      top: 0,
      bottom: 0,
      child: Center(
        child: SizedBox(
          width: 26,
          height: trackHeight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (details) =>
                _updateFrom(details.localPosition.dy, trackHeight),
            onVerticalDragUpdate: (details) =>
                _updateFrom(details.localPosition.dy, trackHeight),
            onVerticalDragEnd: (_) => setState(() => _fraction = null),
            onVerticalDragCancel: () => setState(() => _fraction = null),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // The visible rail is thin; the 26px hit box is what makes it
                // grabbable without eating taps on the list.
                AnimatedOpacity(
                  opacity: dragging ? 1 : 0.45,
                  duration: const Duration(milliseconds: 140),
                  child: Container(
                    width: 4,
                    height: trackHeight,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (dragging)
                  Positioned(
                    top: ((_fraction ?? 0) * trackHeight).clamp(
                      0.0,
                      trackHeight - 24,
                    ),
                    child: Container(
                      width: 12,
                      height: 24,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                if (dragging)
                  Positioned(
                    right: 26,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${((_fraction ?? 0) * 100).round()}%',
                        style: context.theme.typography.labelSmall.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
