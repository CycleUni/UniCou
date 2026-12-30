import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../paper/rule_divider.dart';
import 'button.dart';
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
    this.section,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;

  /// Ticked (the current choice of a select).
  final bool selected;
  final bool destructive;

  /// Heading above the first of the entries that share it: a long menu reads as groups. The callers keep a group together.
  final String? section;
  final Key? key;
}

/// Opens a list of [items] next to [anchor] (global coordinates): below it when there is room, else above.
/// Resolves to the tapped item, or null when dismissed.
///
/// With the keyboard: the chosen (else the first) entry has the focus; Up and Down move and wrap, Home and End go to the
/// ends, a letter to the next entry starting with it, all past disabled entries. Enter and Space choose, Esc closes, and the
/// focus is on the control below [context] again; Tab closes and goes on from that control.
Future<UMenuItem<T>?> showUMenuAt<T>(
  BuildContext context, {
  required Rect anchor,
  required List<UMenuItem<T>> items,
  bool matchWidth = false,
}) async {
  final c = context.appColors;
  final byKey = _choosing();
  var leave = _Leave.pointer;
  final picked = await trackOverlay(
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
          return SelectionContainer.disabled(
            child: Material(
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
                    child: _MenuKeys<T>(
                      items: items,
                      focusFirst: byKey,
                      onLeave: (how) => leave = how,
                      builder: (row) => SingleChildScrollView(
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
                                if (items[n].section case final name? when n == 0 || items[n - 1].section != name) _MenuHeading(name),
                                items[n].selected ? _ShowOnOpen(child: row(n)) : row(n),
                              ],
                            ],
                          ),
                        ),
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
  if (leave != _Leave.pointer && context.mounted) _focusBelow(context, leave);
  return picked;
}

/// How a menu was left: by a click or tap, or with a key that keeps the focus on its button, or moves it past.
enum _Leave { pointer, stay, next, previous }

/// Enter or Space is what runs this (a click has neither down).
bool _choosing() => HardwareKeyboard.instance.logicalKeysPressed.any(_chooseKeys.contains);

final _chooseKeys = {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.space};

/// Focuses the control that opened the menu (a click on it had not), or the one after or before it.
void _focusBelow(BuildContext context, _Leave leave) {
  bool inside(FocusNode n) {
    var found = n.context == context;
    n.context?.visitAncestorElements((e) {
      found = found || e == context;
      return !found;
    });
    return found;
  }

  final node = FocusManager.instance.rootScope.descendants.where((n) => n.canRequestFocus && !n.skipTraversal && inside(n)).firstOrNull;
  if (node == null) return;
  switch (leave) {
    case _Leave.next:
      node.nextFocus();
    case _Leave.previous:
      node.previousFocus();
    case _Leave.stay || _Leave.pointer:
      node.requestFocus();
  }
}

/// The keyboard of an open menu; [builder] gets the rows by their place.
class _MenuKeys<T> extends StatefulWidget {
  const _MenuKeys({required this.items, required this.focusFirst, required this.onLeave, required this.builder});

  final List<UMenuItem<T>> items;

  /// Opened with the keyboard: an entry has the focus at once.
  final bool focusFirst;
  final ValueChanged<_Leave> onLeave;
  final Widget Function(Widget Function(int index) row) builder;

  @override
  State<_MenuKeys<T>> createState() => _MenuKeysState<T>();
}

class _MenuKeysState<T> extends State<_MenuKeys<T>> {
  late final _nodes = [for (final _ in widget.items) FocusNode()];

  /// The entries that can be chosen, in order.
  late final _open = [
    for (var i = 0; i < widget.items.length; i++)
      if (widget.items[i].enabled) i,
  ];

  /// The chosen entry, else the first.
  late final int? _start = _open.where((i) => widget.items[i].selected).firstOrNull ?? _open.firstOrNull;

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _focus(int? index) {
    if (index == null) return;
    final node = _nodes[index]..requestFocus();
    for (final policy in const [ScrollPositionAlignmentPolicy.keepVisibleAtEnd, ScrollPositionAlignmentPolicy.keepVisibleAtStart]) {
      Scrollable.ensureVisible(node.context!, alignmentPolicy: policy).ignore();
    }
  }

  /// The entry [step] places on from the one with the focus, around the ends.
  int? _from(int step) {
    final at = _open.indexWhere((i) => _nodes[i].hasFocus);
    if (_open.isEmpty || at < 0) return _start;
    return _open[(at + step) % _open.length];
  }

  /// The next entry that starts with [letter].
  int? _startingWith(String letter) {
    final at = _open.indexWhere((i) => _nodes[i].hasFocus);
    final after = [..._open.skip(at + 1), ..._open.take(at + 1)];
    return after.where((i) => widget.items[i].label.toLowerCase().startsWith(letter.toLowerCase())).firstOrNull;
  }

  void _leave(_Leave how) {
    widget.onLeave(how);
    Navigator.of(context).pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _focus(_from(1));
      case LogicalKeyboardKey.arrowUp:
        _focus(_from(-1));
      case LogicalKeyboardKey.home:
        _focus(_open.firstOrNull);
      case LogicalKeyboardKey.end:
        _focus(_open.lastOrNull);
      case LogicalKeyboardKey.escape:
        _leave(_Leave.stay);
      case LogicalKeyboardKey.tab:
        _leave(keys.isShiftPressed ? _Leave.previous : _Leave.next);
      case final k when _chooseKeys.contains(k):
        // Held down since it opened the menu: that chooses nothing.
        return e is KeyRepeatEvent ? KeyEventResult.handled : KeyEventResult.ignored;
      default:
        final letter = e.character;
        if (letter == null || letter.trim().isEmpty) return KeyEventResult.ignored;
        _focus(_startingWith(letter));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    // Opened with the mouse no entry is marked, but the keys work.
    autofocus: !widget.focusFirst || _start == null,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: _onKey,
    child: widget.builder(
      (i) => _MenuRow<T>(
        item: widget.items[i],
        focusNode: _nodes[i],
        autofocus: widget.focusFirst && i == _start,
        onChoose: () {
          if (_choosing()) widget.onLeave(_Leave.stay);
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

/// Names a group of entries. Not an entry itself: the keys pass over it.
class _MenuHeading extends StatelessWidget {
  const _MenuHeading(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
    child: Padding(
      // In line with the entries' icons (see _MenuRow).
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Semantics(header: true, child: Text(name, style: Theme.of(context).textTheme.labelMedium!.tinted(context.appColors.inkSoft))),
    ),
  );
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({required this.item, required this.focusNode, required this.autofocus, required this.onChoose});
  final UMenuItem<T> item;
  final FocusNode focusNode;
  final bool autofocus;

  /// Just before the menu closes with [item].
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return UTappable(
      key: item.key,
      focusNode: focusNode,
      autofocus: autofocus,
      onTap: item.enabled
          ? () {
              onChoose();
              Navigator.of(context).pop(item);
            }
          : null,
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

/// A secondary button with a name that opens a menu of [items]: two or more actions of one kind (the exports of an exam).
class UButtonMenu<T> extends StatelessWidget {
  const UButtonMenu({super.key, required this.items, required this.onSelected, required this.label, this.icon});

  final List<UMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => UButton.secondary(
    icon: icon,
    // Not awaited by the button: it does not spin while its menu is open.
    onPressed: items.isEmpty ? null : () => unawaited(_open(context)),
    label: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label)),
        const SizedBox(width: 4),
        const Icon(AppIcons.chevronDown),
      ],
    ),
  );

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final picked = await showUMenuAt<T>(context, anchor: box.localToGlobal(Offset.zero) & box.size, items: items);
    if (picked != null) onSelected(picked.value);
  }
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
