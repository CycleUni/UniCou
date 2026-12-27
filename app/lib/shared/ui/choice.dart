import 'dart:math' as math;

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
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

/// A row of joined choices, one selected (accent-soft ground, accent text). Segments share the
/// width equally whenever the parent stretches the row to a tight width (a form column, a dialog)
/// or [expand] is set; in a loose parent (a toolbar) the row keeps its intrinsic width. Without
/// this, a stretched row left the segments at intrinsic width on the left and blank space inside
/// the frame on the right.
class USegmented<T> extends StatelessWidget {
  const USegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand,
    this.showIcons = true,
  });

  final List<USegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;

  /// Null (default): fill when the parent stretches the row to a tight width, shrink-wrap
  /// otherwise. True: always fill the available width. False: always shrink-wrap, even in a
  /// stretched parent. Either way every segment is the same width.
  final bool? expand;
  final bool showIcons;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // A tight width means the parent stretched us (form column, dialog): fill it equally,
      // unless the caller explicitly asked to shrink-wrap.
      final fill = expand ?? constraints.hasTightWidth;
      final c = context.appColors;
      final lw = context.ui.lineWidth;
      var text = Theme.of(context).textTheme.labelLarge!;
      // Shrink-wrapped segments still share one width (the widest label, check slot included),
      // so segments never differ in width and selection never shifts the row. The width is
      // capped by the available space so a narrow parent squeezes labels instead of overflowing.
      double? cellWidth;
      // Equal narrow cells (four English labels on a phone): without its icon a word stays whole instead of breaking.
      var icons = true;
      var longestWord = 0.0;
      final room = (constraints.maxWidth - lw * (segments.length - 1)) / math.max(1, segments.length) - (fill ? 16 : 24);
      if (segments.isNotEmpty && constraints.maxWidth.isFinite) {
        for (final word in {for (final s in segments) ...s.label.split(' ')}) {
          final painter = TextPainter(
            text: TextSpan(text: word, style: text),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          // CJK breaks between any two characters, so only a word of another script can be cut.
          if (RegExp(r'^[\x21-\u024F]+$').hasMatch(word)) longestWord = math.max(longestWord, painter.width);
          painter.dispose();
        }
        if (longestWord + AppIconSize.sm + AppSpacing.sm > room) icons = false;
        // Still a few pixels too wide without the icon: slightly smaller letters, not "Standar-d".
        if (longestWord >= room && room > 0) text = text.copyWith(fontSize: text.fontSize! * math.max(0.8, (room - 1) / longestWord));
      }
      if (!fill && segments.isNotEmpty) {
        var widest = 0.0;
        for (final seg in segments) {
          final painter = TextPainter(
            text: TextSpan(text: seg.label, style: text),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final w = painter.width + AppIconSize.sm + AppSpacing.sm + 24;
          painter.dispose();
          if (w > widest) widest = w;
        }
        final cap = constraints.maxWidth.isFinite ? (constraints.maxWidth - lw * (segments.length - 1)) / segments.length : double.infinity;
        final floor = cap < context.ui.minTarget ? cap : context.ui.minTarget;
        cellWidth = widest.clamp(floor, cap);
      }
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
            final hovered = s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
            final pressed = s.contains(WidgetState.pressed);
            final fg = s.contains(WidgetState.disabled) ? c.muted : (on ? c.accent : c.ink);
            final base = on ? c.accentSoft : (hovered || pressed ? c.paper : c.card);
            final body = DecoratedBox(
              decoration: BoxDecoration(
                color: pressed ? uPressedGround(base, c.ink) : base,
                // Focus inside the clip: the same accent frame, inset (D43).
                border: s.contains(WidgetState.focused) ? Border.all(color: c.accent, width: lw * 2) : null,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: context.ui.minTarget),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: fill ? 8 : 12, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (on && icons) ...[
                        // Same size as the segment icon it replaces, so selection never shifts the label.
                        Icon(AppIcons.check, size: AppIconSize.sm, color: fg),
                        const SizedBox(width: AppSpacing.sm),
                      ] else if (icons && showIcons && seg.icon != null) ...[
                        Icon(seg.icon, size: AppIconSize.sm, color: fg),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Flexible(
                        // Three lines before an ellipsis: a long label beside two others on a phone stays whole.
                        child: Text(
                          seg.label,
                          maxLines: 3,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: text.tinted(fg),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            // Segment labels are controls, not content: no I-beam cursor, never part of a text selection.
            // UTappable already sets the click cursor.
            return SelectionContainer.disabled(child: body);
          },
        );
        row.add(fill ? Expanded(child: cell) : SizedBox(width: cellWidth, child: cell));
      }
      final framed = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(color: c.lineStrong, width: lw),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.button),
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: row,
            ),
          ),
        ),
      );
      // Explicit shrink-wrap inside a stretched parent: loosen the tight width so the frame
      // hugs the segments instead of leaving blank space inside it on the right.
      if (!fill && constraints.hasTightWidth) {
        return Align(alignment: AlignmentDirectional.centerStart, heightFactor: 1, child: framed);
      }
      return framed;
    },
  );
}

/// A small square-cornered choice: a filter that toggles, or one of a set. Without [onSelected] it is a plain
/// label. A [danger] chip is an on/off switch whose "on" is hard to take back in front of the class
/// (revealing the key, names on the projector): danger frame and text even while off, so it never
/// reads as one of the ordinary toggles beside it (D11).
class UChip extends StatelessWidget {
  const UChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onSelected,
    this.icon,
    this.onDeleted,
    this.showCheck = true,
    this.danger = false,
    this.expand = false,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final IconData? icon;
  final VoidCallback? onDeleted;
  final bool showCheck;
  final bool danger;

  /// Fill the available width (for equal-width chip rows) instead of shrink-wrapping.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final text = Theme.of(context).textTheme.labelLarge!;
    Widget face(Set<WidgetState> s) {
      final pressed = s.contains(WidgetState.pressed);
      final active = s.contains(WidgetState.hovered) || pressed || s.contains(WidgetState.focused);
      final fg = s.contains(WidgetState.disabled) && onSelected != null
          ? c.muted
          : danger
          ? c.onDangerSoft
          : (selected ? c.accent : c.ink);
      final lead = selected && showCheck ? AppIcons.check : icon;
      final base = selected ? (danger ? c.dangerSoft : c.accentSoft) : (active ? c.paper : c.card);
      final body = DecoratedBox(
        decoration: BoxDecoration(
          color: pressed ? uPressedGround(base, c.ink) : base,
          borderRadius: BorderRadius.circular(AppRadius.chip),
          // Selection is the accent-soft ground plus accent text/check, no accent frame;
          // danger keeps its frame (D11), focus draws the shared ring around the chip.
          border: Border.all(color: danger ? c.danger : c.lineStrong, width: lw),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34),
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: lead == null ? 12 : 8, end: onDeleted == null ? 12 : 0),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (lead != null) ...[Icon(lead, size: AppIconSize.xs, color: fg), const SizedBox(width: AppSpacing.sm)],
                Flexible(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.tinted(fg)),
                ),
                if (onDeleted != null)
                  UTappable(
                    onTap: onDeleted,
                    tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                    // A full touch target for the delete mark (D44); the chip grows to fit it.
                    builder: (_, s) => SizedBox.square(
                      dimension: context.ui.minTarget,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: s.contains(WidgetState.pressed)
                              ? uPressedGround(c.accentSoft, c.ink)
                              : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
                              ? c.accentSoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(AppRadius.chip),
                        ),
                        child: Center(
                          child: Icon(AppIcons.x, size: AppIconSize.xs, color: c.inkSoft),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // Chip labels are controls, not content: no I-beam cursor, never part of a text selection.
      // UTappable already sets the click cursor; a plain label chip keeps the default cursor.
      return SelectionContainer.disabled(child: body);
    }

    // A full touch-target tap area around the 34 px chip (56 in projector mode).
    Widget sized(Widget w) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.ui.minTarget, minWidth: context.ui.minTarget),
      child: expand ? Center(child: w) : Center(widthFactor: 1, child: w),
    );
    if (onSelected == null) return sized(Semantics(container: true, label: label, excludeSemantics: true, child: face(const {})));
    return UTappable(
      onTap: () => onSelected!(!selected),
      selected: selected,
      semanticLabel: label,
      excludeChildSemantics: onDeleted == null,
      builder: (_, s) => sized(s.contains(WidgetState.focused) ? UFocusRing(radius: AppRadius.chip, child: face(s)) : face(s)),
    );
  }
}

/// An on/off switch: a button-radius track with a square-cornered knob (D40, no pills). Off is a gray groove with a
/// paper knob, so that it reads as a switch and not as an empty box; on fills ink-blue with the same knob. The knob slides (and stretches a little while pressed).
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
        final duration = animate ? AppMotion.base : Duration.zero;
        // Pressed deepens the track one step (D43), on top of the knob stretch.
        // Off and disabled is the only one with a hollow track.
        final base = value ? (off ? c.line : c.accent) : (off ? c.paper : c.lineStrong);
        final track = pressed && !off ? uPressedGround(base, c.ink) : base;
        final hollow = !value && off;
        final knob = hollow ? c.line : c.paper;
        final frame = focused ? c.accent : (hollow ? c.line : track);
        return SizedBox(
          width: context.ui.minTarget > 56 ? context.ui.minTarget : 56,
          height: context.ui.minTarget,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              curve: AppMotion.curve,
              width: 48,
              height: 28,
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                color: track,
                // D40: no pills. The switch track uses the button radius.
                borderRadius: BorderRadius.circular(AppRadius.button),
                border: Border.all(color: frame, width: focused ? lw * 2 : lw),
              ),
              child: AnimatedAlign(
                duration: duration,
                curve: AppMotion.curve,
                alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                child: AnimatedContainer(
                  duration: duration,
                  // A pressed knob stretches a little, like a finger pushing it.
                  width: pressed ? 26 : 20,
                  height: 20,
                  decoration: BoxDecoration(color: knob, borderRadius: BorderRadius.circular(AppRadius.tag)),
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
    final lw = context.ui.lineWidth;
    return UTappable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      button: false,
      toggled: value,
      semanticLabel: semanticLabel,
      builder: (context, s) {
        final off = s.contains(WidgetState.disabled);
        final focused = s.contains(WidgetState.focused);
        final base = value ? (off ? c.line : c.accent) : c.card;
        return SizedBox.square(
          dimension: context.ui.minTarget,
          child: Center(
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: s.contains(WidgetState.pressed) && !off ? uPressedGround(base, c.ink) : base,
                borderRadius: BorderRadius.circular(AppRadius.tag),
                border: Border.all(
                  color: value && !focused ? Colors.transparent : (focused ? c.accent : c.lineStrong),
                  width: focused ? lw * 2 : lw * 1.5,
                ),
              ),
              child: value ? Icon(AppIcons.check, size: AppIconSize.xs, color: c.onAccent) : null,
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
      // Always a control row, even while disabled: URow excludes its text from selection and
      // keeps the default cursor instead of falling back to a selectable information row.
      onTap: () => onChanged?.call(!value),
      // What a switch does is never cut off.
      threeLine: true,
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
      onTap: () => onChanged?.call(!value),
      leading: ExcludeFocus(
        child: UCheckbox(value: value, onChanged: onChanged),
      ),
    ),
  );
}

/// A ruled track with a round handle; [divisions] snaps it to steps. Keyboard focusable: arrow keys
/// step it, and the handle takes the shared focus ring (D43).
class USlider extends StatefulWidget {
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

  @override
  State<USlider> createState() => _USliderState();
}

class _USliderState extends State<USlider> {
  var _focused = false;

  double _snap(double v) {
    final w = widget;
    final x = v.clamp(w.min, w.max);
    if (w.divisions == null || w.divisions! <= 0) return x;
    final step = (w.max - w.min) / w.divisions!;
    return w.min + ((x - w.min) / step).round() * step;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final value = w.value;
    final onChanged = w.onChanged;
    final onChangeEnd = w.onChangeEnd;
    final divisions = w.divisions;
    final label = w.label;
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final enabled = onChanged != null;
    final t = w.max == w.min ? 0.0 : ((value - w.min) / (w.max - w.min)).clamp(0.0, 1.0);
    final step = divisions != null && divisions > 0 ? (w.max - w.min) / divisions : (w.max - w.min) / 20;
    return Semantics(
      slider: true,
      enabled: enabled,
      label: label,
      value: value.toStringAsFixed(divisions == null ? 2 : 0),
      increasedValue: _snap(value + step).toStringAsFixed(divisions == null ? 2 : 0),
      decreasedValue: _snap(value - step).toStringAsFixed(divisions == null ? 2 : 0),
      onIncrease: enabled ? () => onChanged(_snap(value + step)) : null,
      onDecrease: enabled ? () => onChanged(_snap(value - step)) : null,
      child: LayoutBuilder(
        builder: (context, box) {
          const knob = 20.0;
          final usable = (box.maxWidth - knob).clamp(1.0, double.infinity);
          double at(double dx) => _snap(w.min + ((dx - knob / 2) / usable).clamp(0.0, 1.0) * (w.max - w.min));
          return Focus(
            canRequestFocus: enabled,
            onFocusChange: (v) => setState(() => _focused = v),
            onKeyEvent: (_, event) {
              if (!enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
              final dir = switch (event.logicalKey) {
                LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => 1,
                LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -1,
                _ => 0,
              };
              if (dir == 0) return KeyEventResult.ignored;
              final next = _snap(value + dir * step);
              onChanged.call(next);
              onChangeEnd?.call(next);
              return KeyEventResult.handled;
            },
            child: SelectionContainer.disabled(
              child: MouseRegion(
                cursor: enabled ? SystemMouseCursors.grab : MouseCursor.defer,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: enabled ? (d) => onChanged.call(at(d.localPosition.dx)) : null,
                  onTapUp: enabled && onChangeEnd != null ? (d) => onChangeEnd.call(at(d.localPosition.dx)) : null,
                  onHorizontalDragUpdate: enabled ? (d) => onChanged.call(at(d.localPosition.dx)) : null,
                  onHorizontalDragEnd: enabled && onChangeEnd != null ? (_) => onChangeEnd.call(value) : null,
                  child: SizedBox(
                    height: context.ui.minTarget,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Positioned(
                          left: knob / 2,
                          right: knob / 2,
                          child: Container(
                            height: 4,
                            decoration: BoxDecoration(color: c.rule, borderRadius: BorderRadius.circular(AppRadius.tag)),
                          ),
                        ),
                        Positioned(
                          left: knob / 2,
                          width: usable * t,
                          child: Container(
                            height: 4,
                            decoration: BoxDecoration(
                              color: enabled ? c.accent : c.line,
                              borderRadius: BorderRadius.circular(AppRadius.tag),
                            ),
                          ),
                        ),
                        Positioned(
                          left: usable * t,
                          child: Container(
                            width: knob,
                            height: knob,
                            decoration: BoxDecoration(
                              color: _focused ? c.accentSoft : c.card,
                              shape: BoxShape.circle,
                              border: Border.all(color: enabled ? c.accent : c.line, width: _focused ? lw * 3 : lw * 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
