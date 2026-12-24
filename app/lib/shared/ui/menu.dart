import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../paper/rule_divider.dart';
import 'inset_ground.dart';
import 'overlay_depth.dart';
import 'tappable.dart';

/// One line of a [UMenuButton] / [showUMenuAt] list.
class UMenuItem<T> {
  const UMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
    this.selected = false,
    this.destructive = false,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;

  /// Ticked (the current choice of a select).
  final bool selected;
  final bool destructive;
  final Key? key;
}

/// Opens a list of [items] next to [anchor] (global coordinates): below it when there is room, else above.
/// Resolves to the tapped item, or null when dismissed.
Future<UMenuItem<T>?> showUMenuAt<T>(
  BuildContext context, {
  required Rect anchor,
  required List<UMenuItem<T>> items,
  bool matchWidth = false,
}) {
  final c = context.appColors;
  return trackOverlay(
    showGeneralDialog<UMenuItem<T>>(
      context: context,
      useRootNavigator: true,
      anchorPoint: anchor.center,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 120),
      transitionBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      pageBuilder: (route, _, _) => Builder(
        builder: (ctx) {
          // Half-open foldables: the route puts the menu on the anchor's side of the fold, so the anchor is measured from
          // there and the insets are that side's.
          final mq = MediaQuery.of(ctx);
          final at = anchor.shift(-_sideOrigin(MediaQuery.of(route), anchor.center));
          return Material(
            type: MaterialType.transparency,
            child: CustomSingleChildLayout(
              delegate: _MenuLayout(anchor: at, padding: mq.padding + mq.viewInsets, matchWidth: matchWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.raised,
                  // A floating surface takes the dialog radius; the rows inside inset their own
                  // ground by 4 with concentric 8px corners (see _MenuRow), so a selected row is
                  // a rounded object, not a square band. Only the vertical 4 stays here.
                  borderRadius: BorderRadius.circular(AppRadius.dialog),
                  border: Border.all(color: c.lineStrong, width: ctx.ui.lineWidth),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.dialog),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: IntrinsicWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var n = 0; n < items.length; n++) ...[
                            // Destructive lines sit last (callers order them so) behind a rule that sets them apart.
                            if (items[n].destructive && n > 0 && !items[n - 1].destructive)
                              // Inset like the row grounds, so the rule spans the same width it did
                              // when the menu padded all four sides by 4.
                              const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: RuleDivider(height: 9)),
                            items[n].selected ? _ShowOnOpen(child: _MenuRow(item: items[n])) : _MenuRow(item: items[n]),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// The top left corner of the part of the window an overlay anchored at [point] is given (0, 0 without a separating fold).
Offset _sideOrigin(MediaQueryData window, Offset point) {
  final sides = DisplayFeatureSubScreen.subScreensInBounds(Offset.zero & window.size, DisplayFeatureSubScreen.avoidBounds(window));
  return sides.firstWhere((s) => s.contains(point), orElse: () => sides.first).topLeft;
}

/// Scrolls the current choice into the middle of a long list when the menu opens.
class _ShowOnOpen extends StatefulWidget {
  const _ShowOnOpen({required this.child});
  final Widget child;

  @override
  State<_ShowOnOpen> createState() => _ShowOnOpenState();
}

class _ShowOnOpenState extends State<_ShowOnOpen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5).ignore();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({required this.item});
  final UMenuItem<T> item;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return UTappable(
      key: item.key,
      onTap: item.enabled ? () => Navigator.of(context).pop(item) : null,
      selected: item.selected ? true : null,
      builder: (context, s) {
        final fg = !item.enabled ? c.muted : (item.destructive ? c.danger : (item.selected ? c.accent : c.ink));
        // The shared inset ground at the menu's scale: inset 4 inside the menu's dialog-radius
        // (12) frame, so the row's 8px corners are concentric with it (12 - 4 = 8, same center)
        // instead of the row language's 8 inset / 12 corners. Selection is the tick and the
        // tint, no frame; focus is the inset frame, inside the menu's clip (D43).
        final body = UInsetGround(
          states: s,
          selected: item.selected,
          inset: const EdgeInsets.symmetric(horizontal: 4),
          radius: AppRadius.card,
          selectedFrame: false,
          focusStyle: UInsetFocusStyle.frame,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.ui.minTarget),
            child: Padding(
              // 10 + the menu's 4px inset keeps the label at its old 14px from the menu edge.
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  if (item.icon != null) ...[Icon(item.icon, size: AppIconSize.md, color: fg), const SizedBox(width: 12)],
                  Expanded(child: Text(item.label, style: text.bodyMedium!.tinted(fg))),
                  if (item.selected) ...[const SizedBox(width: 12), Icon(AppIcons.check, size: AppIconSize.sm, color: c.accent)],
                ],
              ),
            ),
          ),
        );
        // Menu row labels are controls, not content: no I-beam cursor, never part of a text selection.
        // UTappable already sets the click cursor.
        return SelectionContainer.disabled(child: body);
      },
    );
  }
}

class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.anchor, required this.padding, required this.matchWidth});

  final Rect anchor;
  final EdgeInsets padding;
  final bool matchWidth;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final below = constraints.maxHeight - padding.bottom - anchor.bottom - _margin;
    final above = anchor.top - padding.top - _margin;
    // Never more than the window holds: it may have been folded or turned since the menu opened, with the anchor now outside.
    final room = math.max(0.0, constraints.maxHeight - padding.vertical - _margin * 2);
    final maxH = (below >= 200 || below >= above ? below : above).clamp(0.0, math.min(480.0, room)).toDouble();
    final maxW = constraints.maxWidth - _margin * 2;
    final w = matchWidth ? anchor.width.clamp(160.0, maxW) : null;
    return BoxConstraints(minWidth: w ?? 180.0.clamp(0, maxW), maxWidth: w ?? 320.0.clamp(0, maxW), maxHeight: maxH);
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final below = size.height - padding.bottom - anchor.bottom - _margin;
    final top = child.height <= below ? anchor.bottom + 2 : anchor.top - child.height - 2;
    final left = (matchWidth ? anchor.left : anchor.right - child.width).clamp(_margin, size.width - child.width - _margin);
    final highest = padding.top + _margin;
    return Offset(left, top.clamp(highest, math.max(highest, size.height - child.height - _margin)));
  }

  @override
  bool shouldRelayout(_MenuLayout old) => old.anchor != anchor || old.padding != padding || old.matchWidth != matchWidth;
}

/// A button (by default the "more" dots) that opens a menu of [items].
class UMenuButton<T> extends StatelessWidget {
  const UMenuButton({super.key, required this.items, required this.onSelected, this.icon = AppIcons.ellipsis, this.tooltip, this.child});

  final List<UMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final IconData icon;
  final String? tooltip;

  /// A custom face instead of the icon (e.g. an avatar).
  final Widget? child;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final picked = await showUMenuAt<T>(context, anchor: box.localToGlobal(Offset.zero) & box.size, items: items);
    if (picked != null) onSelected(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final box = context.ui.minTarget;
    return Builder(
      builder: (context) => UTappable(
        onTap: items.isEmpty ? null : () => _open(context),
        tooltip: tooltip ?? MaterialLocalizations.of(context).showMenuTooltip,
        builder: (context, s) {
          final pressed = s.contains(WidgetState.pressed);
          final active = pressed || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
          final base = active ? c.accentSoft : Colors.transparent;
          final face =
              child ??
              SizedBox.square(
                dimension: box,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pressed ? uPressedGround(base, c.ink) : base,
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                  child: Icon(icon, size: AppIconSize.xl, color: IconTheme.of(context).color ?? c.ink),
                ),
              );
          // The face is a control (e.g. the user menu's avatar and name), not content: no I-beam
          // cursor, never part of a text selection. UTappable already sets the click cursor.
          return SelectionContainer.disabled(child: s.contains(WidgetState.focused) ? UFocusRing(child: face) : face);
        },
      ),
    );
  }
}
