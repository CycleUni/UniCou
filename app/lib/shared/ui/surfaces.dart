import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'tappable.dart';

/// A sheet of card stock on the page: card ground, 1px line, 8px corners. With [onTap] the frame turns
/// interactive (lineStrong, accent on hover / press).
class UCard extends StatelessWidget {
  const UCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.color,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    Widget face(Color border, Color ground) => DecoratedBox(
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: border, width: lw),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(padding: padding, child: child),
      ),
    );
    final body = onTap == null
        ? face(c.line, color ?? c.card)
        : UTappable(
            onTap: onTap,
            semanticLabel: semanticLabel,
            builder: (context, s) {
              final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
              return face(active ? c.accent : c.lineStrong, color ?? c.card);
            },
          );
    return Padding(padding: margin, child: body);
  }
}

/// One line of a list (the ListTile of this app): optional [leading], a [title] over a [subtitle], optional
/// [trailing]. Tappable rows tint to accent-soft on hover / press. [ruled] rows draw a hairline underneath, so a
/// list of them reads as lines on a ruled page.
class URow extends StatelessWidget {
  const URow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.dense = false,
    this.enabled = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.threeLine = false,
    this.ruled = false,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool dense;
  final bool enabled;
  final EdgeInsetsGeometry padding;

  /// Let the subtitle run to more lines (otherwise two).
  final bool threeLine;

  /// A hairline along the bottom edge.
  final bool ruled;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final rule = ruled
        ? Border(
            bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
          )
        : null;
    Widget content(Set<WidgetState> s) {
      final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
      final fg = enabled ? (selected ? c.accent : c.ink) : c.muted;
      return DecoratedBox(
        decoration: BoxDecoration(color: selected || active ? c.accentSoft : null, border: rule),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: dense ? 44 : (subtitle == null ? 52 : 64)),
          child: Padding(
            padding: padding.add(EdgeInsets.symmetric(vertical: dense ? 6 : 10)),
            child: IconTheme.merge(
              data: IconThemeData(color: enabled ? (selected ? c.accent : c.inkSoft) : c.muted, size: 22),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 16)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DefaultTextStyle(
                          style: (dense ? text.bodyMedium! : text.bodyLarge!).copyWith(color: fg),
                          child: title,
                        ),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: DefaultTextStyle(
                              style: text.bodySmall!.copyWith(color: enabled ? c.inkSoft : c.muted),
                              maxLines: threeLine ? 6 : 2,
                              overflow: TextOverflow.ellipsis,
                              child: subtitle!,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 12), trailing!],
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (!enabled || (onTap == null && onLongPress == null)) {
      return Semantics(container: true, selected: selected ? true : null, child: content(const {}));
    }
    return UTappable(onTap: onTap, onLongPress: onLongPress, selected: selected ? true : null, builder: (_, s) => content(s));
  }
}

/// A row that opens to show [children] below it (the ExpansionTile of this app).
class UExpander extends StatefulWidget {
  const UExpander({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.children = const [],
    this.initiallyExpanded = false,
    this.onExpansionChanged,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final List<Widget> children;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  State<UExpander> createState() => _UExpanderState();
}

class _UExpanderState extends State<UExpander> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: _open,
          child: URow(
            title: widget.title,
            subtitle: widget.subtitle,
            leading: widget.leading,
            trailing: AnimatedRotation(
              turns: _open ? 0.5 : 0,
              duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
              child: const Icon(AppIcons.chevronDown),
            ),
            onTap: () {
              setState(() => _open = !_open);
              widget.onExpansionChanged?.call(_open);
            },
          ),
        ),
        AnimatedSize(
          duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
          alignment: Alignment.topCenter,
          child: _open
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: widget.children)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// A count or a dot on top of [child] (navigation icons), or after it when [inline] (text tabs: on top it would
/// cover the label's last character).
class UBadge extends StatelessWidget {
  const UBadge({super.key, required this.child, this.count, this.dot = false, this.inline = false});

  final Widget child;
  final int? count;
  final bool dot;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final n = count ?? 0;
    if (n <= 0 && !dot) return child;
    // Up to 9, then "9+": a tab only needs to say "there is something", and a single digit stays a circle.
    final label = n > 9 ? '9+' : '$n';
    final mark = n > 0
        ? Container(
            height: 16,
            constraints: const BoxConstraints(minWidth: 16),
            padding: EdgeInsets.symmetric(horizontal: label.length > 1 ? 4 : 0),
            decoration: BoxDecoration(color: c.brick, borderRadius: BorderRadius.circular(8)),
            alignment: Alignment.center,
            // A line exactly one font size tall (height 1, applied to the font's ascent and descent too) and no
            // letter spacing: the digit sits in the circle's centre. Noto Sans TC's own ascent + descent is ~1.45em,
            // so letting the font keep them makes the box taller than the text and drops the digit below centre.
            child: Text(
              label,
              textAlign: TextAlign.center,
              // onTertiary is the card face: >= 4.7:1 on brick in every palette (white on the dark brick was 3.3).
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onTertiary,
                fontWeight: FontWeight.w700,
                height: 1,
                letterSpacing: 0,
                leadingDistribution: TextLeadingDistribution.even,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          )
        : Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: c.brick, shape: BoxShape.circle),
          );
    if (inline) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          const SizedBox(width: 4),
          // Centred: inside a tab the row is as tall as the tab, and the mark keeps its own size.
          Center(child: mark),
        ],
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(top: n > 0 ? -4 : -1, end: n > 0 ? -8 : -1, child: mark),
      ],
    );
  }
}
