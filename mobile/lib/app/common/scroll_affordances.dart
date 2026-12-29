import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

/// The "jump back to the top" bubble.
///
/// Shared by every long list in the app so the gesture means one thing: the
/// feed, the card pack and anything added later all show the same button in the
/// same place.
class BackToTopButton extends StatelessWidget {
  const BackToTopButton({
    super.key,
    required this.visible,
    required this.onTap,
    this.bottom = 104,
  });

  final bool visible;
  final VoidCallback onTap;

  /// Distance from the bottom edge; the default clears the dock.
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Positioned(
      right: 12,
      // Clear of the dock: the shell reserves ~96 plus the system inset.
      bottom: bottom + MediaQuery.paddingOf(context).bottom,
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

/// A slim drag rail on the right edge: hold and slide to jump through a list.
///
/// It is deliberately narrow (4 dp of paint) but grabs a 26 dp column, so it
/// never fights the list for taps while still being easy to catch.
class FastScrollRail extends StatefulWidget {
  const FastScrollRail({
    super.key,
    required this.controller,
    this.heightFactor = 0.38,
  });

  final ScrollController controller;

  /// Share of the screen height the rail covers.
  final double heightFactor;

  @override
  State<FastScrollRail> createState() => _FastScrollRailState();
}

class _FastScrollRailState extends State<FastScrollRail> {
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
    final trackHeight = MediaQuery.sizeOf(context).height * widget.heightFactor;
    return Positioned(
      right: 0,
      top: 0,
      bottom: 0,
      child: Center(
        child: SizedBox(
          width: 26,
          height: trackHeight,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) =>
                _updateFrom(event.localPosition.dy, trackHeight),
            onPointerMove: (event) =>
                _updateFrom(event.localPosition.dy, trackHeight),
            onPointerUp: (_) => setState(() => _fraction = null),
            onPointerCancel: (_) => setState(() => _fraction = null),
            child: Stack(
              alignment: Alignment.center,
              children: [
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

/// The rail uses a raw [Listener] rather than a drag recognizer: a recognizer
/// sitting above a scrollable has to win a gesture arena, and in practice the
/// list took the pointer first, which made the rail feel dead. Raw pointer
/// events are never contested — the rail moves the list on every move event.
