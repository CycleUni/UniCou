import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'surfaces.dart';
import 'tappable.dart';

/// One segment of a [USegmented].
class USegment<T> {
  const USegment({required this.value, required this.label, this.icon, this.key, this.enabled = true});

  final T value;
  final String label;
  final IconData? icon;
  final Key? key;
  final bool enabled;
}

/// A row of joined choices, one selected (accent-soft ground, accent text).
class USegmented<T> extends StatelessWidget {
  const USegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = false,
    this.showIcons = true,
  });

  final List<USegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final bool expand;
  final bool showIcons;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final text = Theme.of(context).textTheme.labelLarge!;
    final row = <Widget>[];
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final on = seg.value == selected;
      if (i > 0) row.add(Container(width: lw, color: c.lineStrong));
      final cell = UTappable(
        key: seg.key,
        onTap: onChanged == null || !seg.enabled ? null : () => onChanged!(seg.value),
        selected: on,
        builder: (context, s) {
          final active = s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed) || s.contains(WidgetState.focused);
          final fg = s.contains(WidgetState.disabled) ? c.muted : (on ? c.accent : c.ink);
          return ColoredBox(
            color: on ? c.accentSoft : (active ? c.paper : c.card),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: context.ui.minTarget - 8),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: expand ? 8 : 12, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (on) ...[
                      Icon(AppIcons.check, size: 16, color: fg),
                      const SizedBox(width: 6),
                    ] else if (showIcons && seg.icon != null) ...[
                      Icon(seg.icon, size: 18, color: fg),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      // Two lines before an ellipsis: a long label (「同儕互評」 beside three others on a phone) stays readable.
                      child: Text(
                        seg.label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: text.copyWith(color: fg),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
      row.add(expand ? Expanded(child: cell) : cell);
    }
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.button),
        border: Border.all(color: c.lineStrong, width: lw),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.button),
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: row,
          ),
        ),
      ),
    );
  }
}

/// A small square-cornered choice: a filter that toggles, or one of a set. Without [onSelected] it is a plain
/// label.
class UChip extends StatelessWidget {
  const UChip({super.key, required this.label, this.selected = false, this.onSelected, this.icon, this.onDeleted, this.showCheck = true});

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final IconData? icon;
  final VoidCallback? onDeleted;
  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final text = Theme.of(context).textTheme.labelLarge!;
    Widget face(Set<WidgetState> s) {
      final active = s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed) || s.contains(WidgetState.focused);
      final fg = s.contains(WidgetState.disabled) && onSelected != null ? c.muted : (selected ? c.accent : c.ink);
      final lead = selected && showCheck ? AppIcons.check : icon;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : (active ? c.paper : c.card),
          borderRadius: BorderRadius.circular(AppRadius.chip),
          border: Border.all(color: selected || active ? c.accent : c.lineStrong, width: lw),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34),
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: lead == null ? 12 : 8, end: onDeleted == null ? 12 : 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (lead != null) ...[Icon(lead, size: 16, color: fg), const SizedBox(width: 6)],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.copyWith(color: fg),
                  ),
                ),
                if (onDeleted != null)
                  UTappable(
                    onTap: onDeleted,
                    tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                    builder: (_, _) => Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(AppIcons.x, size: 16, color: c.inkSoft),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // A 48 px tall tap area around the 34 px chip.
    Widget sized(Widget w) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Center(widthFactor: 1, child: w),
    );
    if (onSelected == null) return sized(Semantics(container: true, label: label, excludeSemantics: true, child: face(const {})));
    return UTappable(
      onTap: () => onSelected!(!selected),
      selected: selected,
      semanticLabel: label,
      excludeChildSemantics: onDeleted == null,
      builder: (_, s) => sized(face(s)),
    );
  }
}

/// An on/off switch: a capsule track with a round knob. Off is paper in a hairline frame with a grey knob; on
/// fills ink-blue with a paper knob. The knob slides (and stretches a little while pressed).
class USwitch extends StatelessWidget {
  const USwitch({super.key, required this.value, required this.onChanged, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final animate = !MediaQuery.disableAnimationsOf(context);
    return UTappable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      button: false,
      toggled: value,
      semanticLabel: semanticLabel,
      builder: (context, s) {
        final off = s.contains(WidgetState.disabled);
        final focused = s.contains(WidgetState.focused);
        final pressed = s.contains(WidgetState.pressed);
        final duration = animate ? const Duration(milliseconds: 160) : Duration.zero;
        // A capsule: off is paper in a hairline frame with a grey knob; on fills ink-blue with a paper knob.
        final track = value ? (off ? c.line : c.accent) : c.paper;
        final knob = value ? c.paper : (off ? c.line : c.muted);
        final frame = focused ? c.accent : (value ? track : c.lineStrong);
        return SizedBox(
          width: 56,
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              width: 48,
              height: 28,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: track,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: frame, width: focused ? 2 : lw),
              ),
              child: AnimatedAlign(
                duration: duration,
                curve: Curves.easeOutCubic,
                alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                child: AnimatedContainer(
                  duration: duration,
                  // A pressed knob stretches a little, like a finger pushing it.
                  width: pressed ? 26 : 20,
                  height: 20,
                  decoration: BoxDecoration(color: knob, borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A square check box: 1px frame, ink-blue fill with a tick when on.
class UCheckbox extends StatelessWidget {
  const UCheckbox({super.key, required this.value, required this.onChanged, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UTappable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      button: false,
      toggled: value,
      semanticLabel: semanticLabel,
      builder: (context, s) {
        final off = s.contains(WidgetState.disabled);
        return SizedBox.square(
          dimension: 48,
          child: Center(
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: value ? (off ? c.line : c.accent) : c.card,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                  color: value ? Colors.transparent : (s.contains(WidgetState.focused) ? c.accent : c.lineStrong),
                  width: 1.5,
                ),
              ),
              child: value ? Icon(AppIcons.check, size: 16, color: c.onAccent) : null,
            ),
          ),
        );
      },
    );
  }
}

/// A row with a title (and subtitle) and a [USwitch]; the whole row toggles.
class USwitchRow extends StatelessWidget {
  const USwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.leading,
    this.padding,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: URow(
      title: title,
      subtitle: subtitle,
      leading: leading,
      padding: padding ?? const EdgeInsets.symmetric(horizontal: 16),
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: ExcludeFocus(
        child: USwitch(value: value, onChanged: onChanged),
      ),
    ),
  );
}

/// A row with a title (and subtitle) and a [UCheckbox] in front; the whole row toggles.
class UCheckRow extends StatelessWidget {
  const UCheckRow({super.key, required this.title, required this.value, required this.onChanged, this.subtitle, this.padding});

  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: URow(
      title: title,
      subtitle: subtitle,
      padding: padding ?? const EdgeInsetsDirectional.only(start: 4, end: 16),
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      leading: ExcludeFocus(
        child: UCheckbox(value: value, onChanged: onChanged),
      ),
    ),
  );
}

/// A ruled track with a round handle; [divisions] snaps it to steps.
class USlider extends StatelessWidget {
  const USlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;

  /// Read out by screen readers with the value.
  final String? label;

  double _snap(double v) {
    final x = v.clamp(min, max);
    if (divisions == null || divisions! <= 0) return x;
    final step = (max - min) / divisions!;
    return min + ((x - min) / step).round() * step;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final enabled = onChanged != null;
    final t = max == min ? 0.0 : ((value - min) / (max - min)).clamp(0.0, 1.0);
    final step = divisions != null && divisions! > 0 ? (max - min) / divisions! : (max - min) / 20;
    return Semantics(
      slider: true,
      enabled: enabled,
      label: label,
      value: value.toStringAsFixed(divisions == null ? 2 : 0),
      increasedValue: _snap(value + step).toStringAsFixed(divisions == null ? 2 : 0),
      decreasedValue: _snap(value - step).toStringAsFixed(divisions == null ? 2 : 0),
      onIncrease: enabled ? () => onChanged!(_snap(value + step)) : null,
      onDecrease: enabled ? () => onChanged!(_snap(value - step)) : null,
      child: LayoutBuilder(
        builder: (context, box) {
          const knob = 20.0;
          final usable = (box.maxWidth - knob).clamp(1.0, double.infinity);
          double at(double dx) => _snap(min + ((dx - knob / 2) / usable).clamp(0.0, 1.0) * (max - min));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? (d) => onChanged!(at(d.localPosition.dx)) : null,
            onTapUp: enabled && onChangeEnd != null ? (d) => onChangeEnd!(at(d.localPosition.dx)) : null,
            onHorizontalDragUpdate: enabled ? (d) => onChanged!(at(d.localPosition.dx)) : null,
            onHorizontalDragEnd: enabled && onChangeEnd != null ? (_) => onChangeEnd!(value) : null,
            child: SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: knob / 2,
                    right: knob / 2,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(color: c.rule, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Positioned(
                    left: knob / 2,
                    width: usable * t,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(color: enabled ? c.accent : c.line, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Positioned(
                    left: usable * t,
                    child: Container(
                      width: knob,
                      height: knob,
                      decoration: BoxDecoration(
                        color: c.card,
                        shape: BoxShape.circle,
                        border: Border.all(color: enabled ? c.accent : c.line, width: lw * 2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
