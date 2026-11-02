import 'package:mui/mui.dart';

// 色调分段：surfaceContainerHigh 的轨道里嵌 secondaryContainer 的选中块。
// 与 material 的 SegmentedButton（描边 + 勾选图标）是两种视觉，按场景选用。
/// Carries the group's corner radius down to the segments, so the selected
/// thumb matches the track instead of guessing from the theme.
class _MSegmentShape extends InheritedWidget {
  const _MSegmentShape({required this.radius, required super.child});

  final BorderRadius radius;

  static BorderRadius of(BuildContext context, BorderRadius fallback) =>
      context.dependOnInheritedWidgetOfExactType<_MSegmentShape>()?.radius ??
      fallback;

  @override
  bool updateShouldNotify(_MSegmentShape oldWidget) =>
      oldWidget.radius != radius;
}

class MSegmentGroup extends StatelessWidget {
  final double? height;
  final List<Widget> children;

  /// Corner radius of the track. Segments inherit it; null keeps the theme.
  final BorderRadius? borderRadius;

  /// Glass material: translucent fill, lit top edge, hairline. Still a rounded
  /// rectangle rather than a pill, so it sits with the rest of the UI.
  final bool glass;

  const MSegmentGroup({
    super.key,
    this.height,
    required this.children,
    this.borderRadius,
    this.glass = false,
  });

  static Color trackColor(BuildContext context) =>
      context.theme.colors.surfaceContainerHigh;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = borderRadius ?? .circular(theme.radii.md);
    final inner = BorderRadius.only(
      topLeft: radius.topLeft - const Radius.circular(3),
      topRight: radius.topRight - const Radius.circular(3),
      bottomLeft: radius.bottomLeft - const Radius.circular(3),
      bottomRight: radius.bottomRight - const Radius.circular(3),
    );
    return Container(
      height: height,
      padding: const .all(4),
      decoration: BoxDecoration(
        color: glass
            ? colors.surfaceContainerHigh.withValues(alpha: 0.55)
            : trackColor(context),
        borderRadius: radius,
        border: glass
            ? .all(
                color: colors.brightness == .dark
                    ? colors.onSurface.withValues(alpha: 0.16)
                    : colors.outlineVariant.withValues(alpha: 0.7),
                width: 1,
              )
            : null,
        boxShadow: glass
            ? [
                BoxShadow(
                  color: colors.shadow.withValues(
                    alpha: colors.brightness == .dark ? 0.30 : 0.06,
                  ),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
        gradient: glass
            ? LinearGradient(
                begin: .topCenter,
                end: .bottomCenter,
                colors: [
                  colors.surface.withValues(alpha: 0.42),
                  colors.surface.withValues(alpha: 0.06),
                ],
              )
            : null,
      ),
      child: _MSegmentShape(
        radius: inner,
        child: Row(
          crossAxisAlignment: .stretch,
          spacing: 2,
          children: [for (final child in children) Expanded(child: child)],
        ),
      ),
    );
  }
}

class MSegment extends StatelessWidget {
  final bool selected;
  final VoidCallback? onTap;
  final String semanticLabel;
  final Widget child;

  const MSegment({
    super.key,
    this.selected = false,
    required this.onTap,
    required this.semanticLabel,
    required this.child,
  });

  static Color selectedColor(BuildContext context) =>
      context.theme.colors.secondaryContainer;

  static Color selectedForeground(BuildContext context) =>
      context.theme.colors.onSecondaryContainer;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final foreground = onTap == null
        ? colors.onSurface.withValues(alpha: theme.states.disabledOpacity)
        : selected
        ? selectedForeground(context)
        : colors.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Builder(
        builder: (context) {
          final radius = _MSegmentShape.of(
            context,
            .circular(theme.radii.sm),
          );
          return MInkWell(
            onTap: onTap,
            enabled: onTap != null,
            borderRadius: radius,
            child: Container(
              alignment: .center,
              decoration: BoxDecoration(
                color: selected ? selectedColor(context) : null,
                borderRadius: radius,
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: foreground),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}

// 跟随所在 MSegment 的前景色（选中 / 禁用）
class MSegmentText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const MSegmentText(this.text, {super.key, required this.style});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: .ellipsis,
      style: style.copyWith(color: IconTheme.of(context).color),
    );
  }
}

class MSegmentOption<T> {
  final T value;
  final String label;
  final IconData? icon;

  const MSegmentOption({required this.value, required this.label, this.icon});
}

// 单选的常用形态；多选、混排图标与自定义内容直接组合 MSegmentGroup + MSegment
class MSegmentedControl<T> extends StatelessWidget {
  final List<MSegmentOption<T>> options;
  final T selected;

  // 为 null 时整组禁用
  final ValueChanged<T>? onChanged;

  final double height;

  const MSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    final style = context.theme.typography.labelLarge.onSurface;
    final changed = onChanged;
    return MSegmentGroup(
      height: height,
      children: [
        for (final option in options)
          MSegment(
            selected: option.value == selected,
            onTap: changed == null ? null : () => changed(option.value),
            semanticLabel: option.label,
            child: option.icon == null
                ? MSegmentText(option.label, style: style)
                : Row(
                    mainAxisSize: .min,
                    spacing: 6,
                    children: [
                      Icon(option.icon, size: 18),
                      Flexible(child: MSegmentText(option.label, style: style)),
                    ],
                  ),
          ),
      ],
    );
  }
}
