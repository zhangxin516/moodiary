import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mui/mui.dart';

/// Height of the dock's pill, not counting its bottom margin.
const double kMoodiaryNavBarHeight = 62;

/// Gap between the pill and the screen's side edges.
const double kMoodiaryNavBarSideMargin = 20;

/// Gap between the pill and the system inset at the bottom edge.
const double kMoodiaryNavBarBottomGap = 12;

const double _kBarPadding = 4;
const double _kShadowRoom = 8;
const double _kIconSize = 24;
const double _kLabelGap = 2;
const double _kLabelInset = 2;
const double _kLabelSize = 10;
const double _kLabelLeading = 14.5;
const double _kMinLabelSize = 9;
const double _kMaxTextScale = 1.15;

const double _kPressGrowth = 1 / 8;
const double _kMaxPressGrowth = 16;
const double _kLensGrowth = 8;
const double _kLensMagnify = 0.16;
const double _kLiftSnap = 0.975;
const double _kLiftRelease = 0.04;
const double _kHoverMagnet = 0.2;
const double _kHoverParallax = 0.5;
const double _kHoverAlpha = 0.08;
const double _kHoverSwell = 0.4;
const double _kJellySpeed = 3;
const double _kJellyStretch = 0.10;
const double _kJellyBrake = 25;
const double _kJellySquash = 0.08;
const double _kJellyAspect = 1.0;
const double _kJellyRest = 3e-3;
const double _kGlowReach = 28;
const double _kGlowGrowth = 3;
const double _kGlowPeak = 0.10;
const double _kOverdrag = 0.35;
const double _kPullLimit = 7 / 32;
const double _kPullStretch = 0.5;
const _kFlingProjection = Duration(milliseconds: 100);

final _trackSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 120),
);
final _pressSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 311,
  ratio: 0.593,
);
final _followSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 1024,
  ratio: 0.9,
);
final _liftSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 250),
);
final _travelSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 400),
  bounce: 0.15,
);
final _jellySpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 100,
  ratio: 0.4,
);
final _settleSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 500),
  bounce: 0.32,
);
final _hoverSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 260),
  bounce: 0.18,
);
final _fadeSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 200),
);
final _glowInSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 100),
);
final _glowOutSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 500),
);

double _rubberBand(double overshoot, double limit) {
  final pull = 1 - 1 / (overshoot.abs() * 0.55 / limit + 1);
  return limit * pull * overshoot.sign;
}

double _saturate(double value) => 1 - 2 / (math.exp(2 * value) + 1);

/// The lens's box, measured from the start edge of the destination at 0.
Rect _lensRect({
  required double position,
  required double stretch,
  required double pitch,
  required double width,
  required double height,
  required double lift,
}) {
  final growth = _kLensGrowth * 2 * lift;
  final lensWidth = (width + growth) * (1 + stretch);
  final lensHeight = (height + growth) * (1 - stretch * _kJellyAspect);
  return Rect.fromLTWH(
    (position + 0.5) * pitch - lensWidth / 2,
    (height - lensHeight) / 2,
    lensWidth,
    lensHeight,
  );
}

/// Spaces destinations so the resting lens overhangs its destination by
/// [_kBarPadding].
({double pitch, double lens, double inset}) _dockLayout(
  double span,
  int count,
) {
  if (count <= 1) {
    return (pitch: span, lens: span, inset: 0);
  }
  final pitch = span / count;
  return (pitch: pitch, lens: pitch, inset: 0);
}

/// A value that springs toward a target the finger may move every frame.
///
/// [AnimationController.animateWith] restarts its ticker, whose first frame
/// reads no elapsed time, so retargeting it on every pointer move holds the
/// value still for as long as the finger keeps moving.
class _Spring extends ChangeNotifier implements ValueListenable<double> {
  _Spring(TickerProvider vsync, this._value, {this.rest = 1e-3}) {
    _ticker = vsync.createTicker(_tick);
  }

  final double rest;

  late final Ticker _ticker;
  double _value;
  double _target = 0;
  SpringSimulation? _simulation;
  SpringDescription? _spring;
  double _now = 0;
  double _start = 0;

  @override
  double get value => _value;

  double get target => _simulation == null ? _value : _target;

  double get velocity => _simulation?.dx(_now - _start) ?? 0;

  double get acceleration {
    final spring = _spring;
    if (_simulation == null || spring == null) {
      return 0;
    }
    return (spring.stiffness * (_target - _value) - spring.damping * velocity) /
        spring.mass;
  }

  void springTo(double target, SpringDescription spring) {
    _simulation = SpringSimulation(
      spring,
      _value,
      target,
      velocity,
      tolerance: Tolerance(
        distance: rest,
        velocity: rest * math.sqrt(spring.stiffness / spring.mass),
      ),
    );
    _spring = spring;
    _target = target;
    if (_ticker.isActive) {
      _start = _now;
      return;
    }
    _now = _start = 0;
    _ticker.start();
  }

  void jumpTo(double value) {
    _simulation = null;
    _ticker.stop();
    _value = value;
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    _now = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final simulation = _simulation!;
    final time = _now - _start;
    if (simulation.isDone(time)) {
      _value = _target;
      _simulation = null;
      _ticker.stop();
    } else {
      _value = simulation.x(time);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// One destination of the dock: an icon over a label.
class MNavDestination {
  final Widget icon;
  final String label;

  const MNavDestination({required this.icon, required this.label});
}

/// The dock's trailing button, which acts on the current page instead of
/// switching to one.
class MNavAction {
  final Widget icon;
  final String? tooltip;
  final VoidCallback? onPressed;

  const MNavAction({required this.icon, this.tooltip, this.onPressed});
}

/// A floating pill of destinations whose selection is a lens that springs
/// between them, after iOS's tab bar.
///
/// Pressing swells the bar and lifts the lens under the finger; dragging slides
/// the lens across the bar, selecting where it is let go, and stretches the bar
/// past either end. The pill itself is frosted glass over the page.
class MNavBar extends StatelessWidget {
  final List<MNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final MNavAction? action;

  const MNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.action,
  });

  /// The dock clears the system inset by [kMoodiaryNavBarBottomGap], as the
  /// gesture bar or three-button nav must never sit on the pill.
  static double _bottomMarginOf(BuildContext context) =>
      kMoodiaryNavBarBottomGap + MediaQuery.paddingOf(context).bottom;

  static double bandHeight(BuildContext context) =>
      kMoodiaryNavBarHeight + _bottomMarginOf(context);

  @override
  Widget build(BuildContext context) {
    final bottomMargin = _bottomMarginOf(context);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _kMaxTextScale,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          kMoodiaryNavBarSideMargin,
          _kShadowRoom,
          kMoodiaryNavBarSideMargin,
          bottomMargin,
        ),
        child: RepaintBoundary(
          child: SizedBox(
            height: kMoodiaryNavBarHeight,
            child: _Dock(
              destinations: destinations,
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              action: action,
            ),
          ),
        ),
      ),
    );
  }
}

class _Dock extends StatefulWidget {
  const _Dock({
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.action,
  });

  final List<MNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final MNavAction? action;

  @override
  State<_Dock> createState() => _DockState();
}

class _DockState extends State<_Dock> with TickerProviderStateMixin {
  late final _lens = _Spring(this, _selectedIndex.toDouble());
  late final _lift = _Spring(this, 0);
  late final _hover = _Spring(this, 0);
  late final _hoverShow = _Spring(this, 0);
  late final _swell = _Spring(this, 0);
  late final _stretch = _Spring(this, 0);
  late final _jelly = _Spring(this, 0, rest: _kJellyRest);
  late final _glow = _Spring(this, 0);
  late final _glowActive = _Spring(this, 0);
  final ValueNotifier<MLiquidGlassGlow> _touchGlow = ValueNotifier(
    MLiquidGlassGlow.none,
  );
  Offset _glowAt = Offset.zero;
  late final Listenable _barMotion = Listenable.merge([_swell, _stretch]);
  late final Listenable _motion = Listenable.merge([_lens, _lift, _jelly]);
  late final Listenable _hoverMotion = Listenable.merge([_hover, _hoverShow]);
  final List<_Spring> _parallax = [];
  int? _pointer;
  int? _pressedIndex;
  double _pressX = 0;
  bool _dragging = false;
  bool _dropping = false;
  VelocityTracker? _tracker;
  Offset? _cursor;
  final ValueNotifier<double?> _hoverAt = ValueNotifier(null);

  int get _cellCount => widget.destinations.length + (widget.action != null ? 1 : 0);

  int get _lastIndex => math.max(0, _cellCount - 1);

  int get _selectedIndex =>
      widget.selectedIndex.clamp(0, math.max(0, widget.destinations.length - 1));

  int get _actionIndex => widget.action == null ? -1 : _cellCount - 1;

  ({double pitch, double lens, double inset}) get _layout =>
      _dockLayout(context.size!.width - _kBarPadding * 2, _cellCount);

  @override
  void initState() {
    super.initState();
    _lens
      ..addListener(_wobble)
      ..addListener(_dropLift);
    _lift.addListener(_dropLift);
    _glow.addListener(_shine);
    _glowActive.addListener(_shine);
    _hoverAt.addListener(_leanContent);
    _syncParallax();
  }

  @override
  void didUpdateWidget(covariant _Dock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncParallax();
    _leanContent();
    final rest = _lensRest;
    if (_pressedIndex == null && _lens.target != rest) {
      _lens.springTo(rest, _travelSpring);
    }
  }

  @override
  void dispose() {
    for (final parallax in _parallax) {
      parallax.dispose();
    }
    _lens.dispose();
    _lift.dispose();
    _hover.dispose();
    _hoverShow.dispose();
    _swell.dispose();
    _stretch.dispose();
    _jelly.dispose();
    _glow.dispose();
    _glowActive.dispose();
    _touchGlow.dispose();
    _hoverAt.dispose();
    super.dispose();
  }

  void _wobble() {
    final velocity = _lens.velocity;
    final braking = math.max(0.0, -_lens.acceleration * velocity.sign);
    final target =
        _kJellyStretch * _saturate(velocity.abs() / _kJellySpeed) -
        _kJellySquash * _saturate(braking / _kJellyBrake);
    if (target != _jelly.target) {
      _jelly.springTo(target, _jellySpring);
    }
  }

  void _shine() {
    final glow = _glow.value;
    _touchGlow.value = MLiquidGlassGlow(
      center: _glowAt,
      reach: _kGlowReach * (1 + _kGlowGrowth * _glowActive.value),
      strength: _kGlowPeak * glow * glow,
    );
  }

  void _syncParallax() {
    while (_parallax.length > _cellCount) {
      _parallax.removeLast().dispose();
    }
    while (_parallax.length < _cellCount) {
      _parallax.add(_Spring(this, 0));
    }
  }

  void _leanContent() {
    final hoverAt = _hoverAt.value;
    for (final (index, parallax) in _parallax.indexed) {
      final offset = hoverAt == null ? 0.0 : hoverAt - index;
      final target = offset.abs() > 0.5
          ? 0.0
          : offset * _kHoverMagnet * _kHoverParallax;
      if (target != parallax.target) {
        parallax.springTo(target, _hoverSpring);
      }
    }
  }


  void _dropLift() {
    if (!_dropping || _pointer != null || _lift.value < _kLiftSnap) {
      return;
    }
    if ((_lens.target - _lens.value).abs() > _kLiftRelease) {
      return;
    }
    _dropping = false;
    _lift.springTo(0, _liftSpring);
  }

  double _positionAt(Offset localPosition) {
    final width = context.size!.width;
    final dx = Directionality.of(context) == TextDirection.ltr
        ? localPosition.dx
        : width - localPosition.dx;
    final layout = _layout;
    final position = (dx - _kBarPadding - layout.inset) / layout.pitch - 0.5;
    if (position < 0) {
      return _rubberBand(position, _kOverdrag);
    }
    if (position > _lastIndex) {
      return _lastIndex + _rubberBand(position - _lastIndex, _kOverdrag);
    }
    return position;
  }

  int _indexAt(double position) => position.round().clamp(0, _lastIndex);

  double _leanAt(double position) {
    final index = _indexAt(position);
    return index + (position - index) * _kHoverMagnet;
  }

  double get _lensRest {
    final hoverAt = _hoverAt.value;
    if (hoverAt == null || _indexAt(hoverAt) != _selectedIndex) {
      return _selectedIndex.toDouble();
    }
    return _leanAt(hoverAt);
  }

  void _leanLens() {
    if (_pressedIndex != null || _indexAt(_lens.target) != _selectedIndex) {
      return;
    }
    final rest = _lensRest;
    if (_lens.target != rest) {
      _lens.springTo(rest, _hoverSpring);
    }
  }

  void _showHover() {
    final cursor = _cursor;
    if (cursor == null || _pointer != null || _cellCount == 0) {
      return;
    }
    final position = _positionAt(cursor);
    final target = _leanAt(position);
    _hoverAt.value = position;
    if (_hoverShow.target == 0 && _hoverShow.value == 0) {
      _hover.jumpTo(target);
    } else {
      _hover.springTo(target, _hoverSpring);
    }
    _hoverShow.springTo(1, _fadeSpring);
    _leanLens();
  }

  void _settleSwell(SpringDescription spring) {
    final target = _cursor == null ? 0.0 : _kHoverSwell;
    if (_pointer == null && _swell.target != target) {
      _swell.springTo(target, spring);
    }
  }

  void _handleHover(PointerHoverEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      return;
    }
    _cursor = event.localPosition;
    _showHover();
    _settleSwell(_settleSpring);
  }

  void _handleExit(PointerExitEvent event) {
    _cursor = null;
    _hoverShow.springTo(0, _fadeSpring);
    _hoverAt.value = null;
    _leanLens();
    _settleSwell(_settleSpring);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_pointer != null || event.buttons & kPrimaryButton == 0) {
      return;
    }
    _pointer = event.pointer;
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.localPosition);
    _hoverShow.springTo(0, _fadeSpring);
    _hoverAt.value = null;
    _swell.springTo(1, _pressSpring);
    _glowAt = event.localPosition;
    _glowActive.jumpTo(0);
    _glow.springTo(1, _glowInSpring);
    _press(event.localPosition);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer == _pointer) {
      _tracker?.addPosition(event.timeStamp, event.localPosition);
      _glowAt = event.localPosition;
      _shine();
      _slide(event.localPosition);
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _pointer) {
      return;
    }
    _pointer = null;
    final tracker = _tracker;
    _tracker = null;
    if (event is PointerUpEvent && tracker != null) {
      _fling(tracker.getVelocity().pixelsPerSecond.dx);
    }
    _release(commit: event is PointerUpEvent);
    _glow.springTo(0, _glowOutSpring);
    _glowActive.springTo(1, _glowOutSpring);
    _stretch.springTo(0, _pressSpring);
    if (_cursor != null) {
      _cursor = event.localPosition;
      _showHover();
    }
    _settleSwell(_pressSpring);
  }

  void _press(Offset localPosition) {
    if (_cellCount == 0) {
      return;
    }
    final index = _indexAt(_positionAt(localPosition));
    _pressedIndex = index;
    _pressX = localPosition.dx;
    _dragging = false;
    _dropping = false;
    _lift.springTo(1, _liftSpring);
    _lens.springTo(index.toDouble(), _travelSpring);
  }

  void _slide(Offset localPosition) {
    if (_pressedIndex == null) {
      return;
    }
    if (!_dragging) {
      if ((localPosition.dx - _pressX).abs() < kTouchSlop) {
        return;
      }
      _dragging = true;
    }
    final size = context.size!;
    final overshoot = localPosition.dx - localPosition.dx.clamp(0.0, size.width);
    _stretch.springTo(
      _rubberBand(overshoot, size.shortestSide * _kPullLimit),
      _trackSpring,
    );
    final position = _positionAt(localPosition);
    _lens.springTo(position, _followSpring);
    final index = _indexAt(position);
    if (index != _pressedIndex) {
      HapticFeedback.selectionClick();
      _pressedIndex = index;
    }
  }

  void _fling(double velocityX) {
    final pressed = _pressedIndex;
    if (!_dragging || pressed == null) {
      return;
    }
    final extent = _layout.pitch;
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final lead =
        velocityX /
        extent *
        direction *
        _kFlingProjection.inMicroseconds /
        Duration.microsecondsPerSecond;
    final index = (_lens.target + lead)
        .round()
        .clamp(pressed - 1, pressed + 1)
        .clamp(0, _lastIndex);
    if (index != pressed) {
      HapticFeedback.selectionClick();
      _pressedIndex = index;
    }
  }

  void _release({required bool commit}) {
    final index = _pressedIndex;
    if (index == null) {
      return;
    }
    _pressedIndex = null;
    _dragging = false;
    _dropping = true;
    final actionIndex = _actionIndex;
    // The trailing cell is a destination like any other while dragging: the
    // lens visits it, the cell highlights, and letting go fires it.
    final onAction = actionIndex >= 0 && index == actionIndex;
    _lens.springTo(
      (commit && !onAction ? index : _selectedIndex).toDouble(),
      _travelSpring,
    );
    _dropLift();
    if (commit) {
      if (onAction) {
        HapticFeedback.lightImpact();
        widget.action?.onPressed?.call();
      } else if (index != widget.selectedIndex) {
        widget.onDestinationSelected(index);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = [
      for (final destination in widget.destinations) destination.label,
    ];
    final labelStyle = context.theme.typography.labelSmall.onSurfaceVariant
        .copyWith(
          fontSize: _kLabelSize,
          height: _kLabelLeading / _kLabelSize,
          letterSpacing: 0,
        );
    final measured = [
      for (final label in labels)
        _measureLabel(context, label, labelStyle),
    ];
    final widest = measured.fold(0.0, (w, s) => math.max(w, s.width));
    final lineHeight = measured.fold(
      _kLabelLeading,
      (h, s) => math.max(h, s.height),
    );

    final bar = ValueListenableBuilder<MLiquidGlassGlow>(
      valueListenable: _touchGlow,
      builder: (_, glow, child) => MLiquidGlass(
        shape: const StadiumBorder(),
        style: MLiquidGlassStyle.dock,
        glow: glow,
        child: child!,
      ),
      child: Material(
        color: Colors.transparent,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerEnd,
          onPointerCancel: _handlePointerEnd,
          child: MouseRegion(
            onHover: _handleHover,
            onExit: _handleExit,
            child: Padding(
              padding: const EdgeInsets.all(_kBarPadding),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final layout = _dockLayout(
                    constraints.maxWidth,
                    _cellCount,
                  );
                  final room = layout.pitch - _kLabelInset * 2;
                  final labelScale = widest <= room
                      ? 1.0
                      : math.max(room / widest, _kMinLabelSize / _kLabelSize);
                  Rect lensRect() => _lensRect(
                    position: _lens.value,
                    stretch: _jelly.value,
                    pitch: layout.pitch,
                    width: layout.lens,
                    height: constraints.maxHeight,
                    lift: _lift.value,
                  );

                  Widget items() => Row(
                    children: [
                      for (final (index, destination)
                          in widget.destinations.indexed)
                        Expanded(
                          child: _DockItem(
                            icon: destination.icon,
                            label: destination.label,
                            selected: index == _selectedIndex,
                            semanticLabel: destination.label,
                            onTap: () => widget.onDestinationSelected(index),
                            labelStyle: labelStyle.copyWith(
                              fontSize: _kLabelSize * labelScale,
                            ),
                            labelHeight: lineHeight,
                            parallax: _parallax[index],
                            lens: _lens,
                            lift: _lift,
                            index: index,
                          ),
                        ),
                      if (widget.action != null)
                        Expanded(
                          child: _DockActionItem(
                            action: widget.action!,
                            onTap: () => widget.action?.onPressed?.call(),
                            lens: _lens,
                            lift: _lift,
                            index: _cellCount - 1,
                          ),
                        ),
                    ],
                  );

                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (_cellCount > 0)
                        AnimatedBuilder(
                          animation: _motion,
                          builder: (_, _) => _Lens(
                            rect: lensRect(),
                            lift: _lift.value,
                          ),
                        ),
                      if (_cellCount > 0)
                        AnimatedBuilder(
                          animation: _hoverMotion,
                          builder: (_, _) => _HoverHighlight(
                            start:
                                layout.inset +
                                (_hover.value + 0.5) * layout.pitch -
                                layout.lens / 2,
                            width: layout.lens,
                            opacity: _hoverShow.value,
                          ),
                        ),
                      // One copy of the destinations, always: the lens swells
                      // the item under it in place, so no clip ever splits the
                      // row into two halves that could drift apart.
                      items(),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    return AnimatedBuilder(
      animation: _barMotion,
      builder: (_, child) => _PressTransform(
        lift: _swell.value,
        pull: Offset(_stretch.value, 0),
        child: child,
      ),
      child: bar,
    );
  }
}

({double width, double height}) _measureLabel(
  BuildContext context,
  String label,
  TextStyle? style,
) {
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
    maxLines: 1,
  )..layout();
  final size = (width: painter.width, height: painter.height);
  painter.dispose();
  return size;
}

/// The pointer's highlight, drawn to the destination under it and leaning a
/// little toward the cursor.
class _HoverHighlight extends StatelessWidget {
  const _HoverHighlight({
    required this.start,
    required this.width,
    required this.opacity,
  });

  final double start;
  final double width;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final alpha = _kHoverAlpha * opacity.clamp(0.0, 1.0);
    if (alpha == 0) {
      return const SizedBox.shrink();
    }
    return Positioned.directional(
      textDirection: Directionality.of(context),
      start: start,
      top: 0,
      bottom: 0,
      width: width,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: context.theme.colors.onSurface.withValues(alpha: alpha),
          shape: const StadiumBorder(),
        ),
      ),
    );
  }
}

/// The selection: a platter in the secondary hue at rest, clearing into a lit
/// pill as it lifts, then settling back. One layer only, so the lens never
/// leaves a second shape behind while it travels.
class _Lens extends StatelessWidget {
  const _Lens({required this.rect, required this.lift});

  final Rect rect;
  final double lift;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final lifted = lift.clamp(0.0, 1.0);
    final rest = colors.secondaryContainer.withValues(alpha: 0.92);
    final raised = colors.surfaceContainerHighest.withValues(alpha: 0.18);
    return Positioned.fromRect(
      rect: rect,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: Color.lerp(rest, raised, lifted)!,
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.onSurface.withValues(alpha: 0.08 + 0.18 * lifted),
              width: 1,
            ),
          ),
          shadows: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: 0.10 + 0.20 * lifted),
              blurRadius: 8 + 10 * lifted,
              offset: Offset(0, 2 + 4 * lifted),
            ),
          ],
        ),
      ),
    );
  }
}
/// One destination: its icon over its label. The icon swells as the lens
/// passes over it, which reads as a magnifier without drawing the row twice.
class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.semanticLabel,
    required this.onTap,
    required this.labelStyle,
    required this.labelHeight,
    required this.parallax,
    required this.lens,
    required this.lift,
    required this.index,
  });

  final Widget icon;
  final String label;
  final bool selected;
  final String semanticLabel;
  final VoidCallback onTap;
  final TextStyle labelStyle;
  final double labelHeight;
  final ValueListenable<double> parallax;
  final ValueListenable<double> lens;
  final ValueListenable<double> lift;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final content = AnimatedBuilder(
      animation: Listenable.merge([parallax, lens, lift]),
      builder: (context, _) {
        final tint = _tintFor(colors, parallax.value);
        final presence = (1 - (lens.value - index).abs()).clamp(0.0, 1.0);
        final scale =
            1 + _kLensMagnify * presence * lift.value.clamp(0.0, 1.0);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: _kLabelInset),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.scale(
                scale: scale,
                child: IconTheme.merge(
                  data: IconThemeData(size: _kIconSize, color: tint),
                  child: icon,
                ),
              ),
              const SizedBox(height: _kLabelGap),
              SizedBox(
                height: labelHeight,
                child: Center(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle.copyWith(color: tint),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
      onTap: onTap,
      child: content,
    );
  }

  Color _tintFor(ColorScheme colors, double parallax) {
    final target = selected
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
    return Color.lerp(
      target,
      colors.onSurface,
      0.2 * parallax.abs().clamp(0.0, 1.0),
    )!;
  }
}
/// The dock's trailing button: a filled circle, which the lens visits and
/// leaves without staying there.
class _DockActionItem extends StatelessWidget {
  const _DockActionItem({
    required this.action,
    required this.onTap,
    required this.lens,
    required this.lift,
    required this.index,
  });

  final MNavAction action;
  final VoidCallback onTap;
  final ValueListenable<double> lens;
  final ValueListenable<double> lift;
  final int index;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final content = AnimatedBuilder(
      animation: Listenable.merge([lens, lift]),
      builder: (context, child) {
        final presence = (1 - (lens.value - index).abs()).clamp(0.0, 1.0);
        final scale =
            1 + _kLensMagnify * presence * lift.value.clamp(0.0, 1.0);
        return Transform.scale(scale: scale, child: child);
      },
      child: SizedBox.square(
        dimension: 42,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primary,
            shape: BoxShape.circle,
          ),
          child: IconTheme.merge(
            data: IconThemeData(size: 20, color: colors.onPrimary),
            child: Center(child: action.icon),
          ),
        ),
      ),
    );
    final tooltip = action.tooltip;
    Widget target = Semantics(
      button: true,
      label: tooltip,
      onTap: onTap,
      child: Center(child: content),
    );
    if (tooltip != null) {
      target = Tooltip(message: tooltip, child: target);
    }
    return target;
  }
}

/// Grows under a press and stretches after a dragging finger, springing back
/// on release, as the bar's lens does.
class _PressTransform extends SingleChildRenderObjectWidget {
  const _PressTransform({
    required this.lift,
    required this.pull,
    super.child,
  });

  final double lift;
  final Offset pull;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPressTransform(lift, pull);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPressTransform renderObject,
  ) {
    renderObject
      ..lift = lift
      ..pull = pull;
  }
}

class _RenderPressTransform extends RenderProxyBox {
  _RenderPressTransform(this._lift, this._pull);

  double _lift;
  Offset _pull;

  double get _pullX => _pull.dx;

  set lift(double value) {
    if (value == _lift) {
      return;
    }
    _lift = value;
    markNeedsPaint();
  }

  set pull(Offset value) {
    if (value == _pull) {
      return;
    }
    _pull = value;
    markNeedsPaint();
  }

  Matrix4 get _transform {
    final panel = Offset.zero & size;
    final swell = 1 + _lift * _growthOf(panel.longestSide);
    final scaleX = swell * (1 + _pullX.abs() / panel.width * _kPullStretch);
    final center = panel.center;
    return Matrix4.diagonal3Values(scaleX, swell, 1)
      ..setTranslationRaw(
        center.dx * (1 - scaleX) + _pull.dx,
        center.dy * (1 - swell),
        0,
      );
  }

  static double _growthOf(double side) =>
      math.min(_kPressGrowth * 2, _kMaxPressGrowth / side);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty || (_lift == 0 && _pull == Offset.zero)) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: layer is TransformLayer ? layer as TransformLayer? : null,
    );
  }
}







