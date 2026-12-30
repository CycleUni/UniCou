import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Something a page can do besides its main action: a button in the page's [ActionBar], or an entry of its "more" menu.
class PageAction {
  const PageAction({
    required this.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.section,
    this.destructive = false,
  });

  /// On the button or on the menu entry, wherever it stands.
  final Key key;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// The heading it stands under in the menu.
  final String? section;

  /// Cannot be undone: always in the menu, last, in red.
  final bool destructive;
}

/// A page's action buttons: at most one [primary], a few [secondary] ones and a [more] menu.
/// With room: one wrapping row, where [more] always stands behind a button. Phones and narrow panes: the [primary] action over the
/// whole width (with [more] at its end) and the [secondary] ones sharing the next row in equal parts; more than three go two to a row, since a quarter of a phone shrinks
/// a label until nobody can read it. On a page with a head of its own the menu is at the end of that head instead.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, this.primary, this.secondary = const [], this.more, this.padding = const EdgeInsets.all(16)});

  /// The first [inline] of [actions] (most used first) are buttons, the others go into the menu, together by section.
  factory ActionBar.of({
    Key? key,
    Widget? primary,
    required List<PageAction> actions,
    int inline = 2,
    Key? moreKey,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) {
    final shown = actions.where((a) => !a.destructive).take(inline).toList();
    final rest = [
      for (final a in actions)
        if (!shown.contains(a)) a,
    ];
    return ActionBar(
      key: key,
      primary: primary,
      padding: padding,
      secondary: [for (final a in shown) UButton.secondary(key: a.key, onPressed: a.onPressed, icon: a.icon, label: Text(a.label))],
      more: rest.isEmpty ? null : MoreMenu(key: moreKey, actions: rest),
    );
  }

  final Widget? primary;
  final List<Widget> secondary;
  final Widget? more;
  final EdgeInsetsGeometry padding;

  /// A pane with less room for its buttons arranges them as a phone does.
  static const _narrow = 400.0;

  @override
  Widget build(BuildContext context) => primary == null && secondary.isEmpty && more == null
      ? const SizedBox.shrink()
      : UKeepClear(
          child: Padding(
            padding: padding,
            child: WindowSize.of(context).isCompact
                ? _phone(context, pane: false)
                : LayoutBuilder(builder: (context, box) => box.maxWidth < _narrow ? _phone(context, pane: true) : _wide()),
          ),
        );

  Widget _wide() {
    final buttons = [?primary, ...secondary];
    final more = this.more;
    return _ButtonRows(
      balanced: more == null,
      children: [
        ...buttons.take(more == null ? buttons.length : buttons.length - 1),
        // The menu goes on to the next row together with the last button, never alone.
        if (more != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (buttons.isNotEmpty) ...[Flexible(child: buttons.last), const SizedBox(width: 8)],
              more,
            ],
          ),
      ],
    );
  }

  Widget _phone(BuildContext context, {required bool pane}) {
    final primary = this.primary;
    var more = this.more;
    final perRow = secondary.length > 3 ? 2 : secondary.length;
    final head = !pane && more != null && UHeadMenu.available(context) ? UHeadMenu(menu: more) : null;
    if (head != null) more = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?head,
        if (primary != null)
          Row(
            children: [
              Expanded(
                child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: primary),
              ),
              if (more != null) ...[const SizedBox(width: 8), more],
            ],
          ),
        for (var start = 0; start < secondary.length; start += perRow) ...[
          if (primary != null || start > 0) const SizedBox(height: 8),
          Row(
            // Beside stacked buttons the menu ends the first one's line.
            crossAxisAlignment: pane ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Expanded(
                child: pane
                    ? UFitRow.stack(children: secondary.skip(start).take(perRow).toList())
                    : UFitRow(
                        // Not under the menu beside it.
                        bleed: primary != null || start > 0 || more == null,
                        children: [
                          for (var i = start; i < start + perRow; i++) i < secondary.length ? secondary[i] : const SizedBox.shrink(),
                        ],
                      ),
              ),
              // Without a primary button the menu ends the first row.
              if (primary == null && start == 0 && more != null) ...[const SizedBox(width: 8), more],
            ],
          ),
        ],
        if (primary == null && secondary.isEmpty && more != null) Align(alignment: AlignmentDirectional.centerEnd, child: more),
      ],
    );
  }
}

/// Buttons in as many rows as they need. [balanced]: the last row does not hold a single leftover while the one above has three
/// or more.
class _ButtonRows extends MultiChildRenderObjectWidget {
  const _ButtonRows({required this.balanced, required super.children});

  final bool balanced;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderButtonRows(balanced);

  @override
  void updateRenderObject(BuildContext context, _RenderButtonRows renderObject) => renderObject.balanced = balanced;
}

class _ButtonRowsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderButtonRows extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ButtonRowsParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _ButtonRowsParentData> {
  _RenderButtonRows(this._balanced);

  static const _gap = 8.0;

  bool _balanced;
  set balanced(bool v) {
    if (v == _balanced) return;
    _balanced = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ButtonRowsParentData) child.parentData = _ButtonRowsParentData();
  }

  static double _width(List<(RenderBox, Size)> row) => row.fold(-_gap, (w, b) => w + _gap + b.$2.width);

  static double _height(List<(RenderBox, Size)> row) => row.fold(0, (h, b) => math.max(h, b.$2.height));

  List<List<(RenderBox, Size)>> _rows(double room, ChildLayouter layout) {
    final rows = <List<(RenderBox, Size)>>[];
    for (final child in getChildrenAsList()) {
      final button = (child, layout(child, BoxConstraints(maxWidth: room)));
      if (rows.isEmpty || _width([...rows.last, button]) > room) {
        rows.add([button]);
      } else {
        rows.last.add(button);
      }
    }
    if (_balanced && rows.length > 1 && rows.last.length == 1) {
      final above = rows[rows.length - 2];
      if (above.length > 2 && _width([above.last, ...rows.last]) <= room) rows.last.insert(0, above.removeLast());
    }
    return rows;
  }

  static Size _size(List<List<(RenderBox, Size)>> rows) =>
      rows.isEmpty ? Size.zero : Size(rows.map(_width).reduce(math.max), rows.fold(-_gap, (h, r) => h + _gap + _height(r)));

  @override
  double computeMinIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0, (w, c) => math.max(w, c.getMinIntrinsicWidth(double.infinity)));
  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.max(0, getChildrenAsList().fold(-_gap, (w, c) => w + _gap + c.getMaxIntrinsicWidth(double.infinity)));
  @override
  double computeMinIntrinsicHeight(double width) => _size(_rows(width, ChildLayoutHelper.dryLayoutChild)).height;
  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);
  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_size(_rows(constraints.maxWidth, ChildLayoutHelper.dryLayoutChild)));

  @override
  void performLayout() {
    final rows = _rows(constraints.maxWidth, ChildLayoutHelper.layoutChild);
    size = constraints.constrain(_size(rows));
    var y = 0.0;
    for (final row in rows) {
      final height = _height(row);
      var x = 0.0;
      for (final (child, box) in row) {
        (child.parentData! as _ButtonRowsParentData).offset = Offset(x, y + (height - box.height) / 2);
        x += box.width + _gap;
      }
      y += height + _gap;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}

/// The "more" menu of a page: [actions] together by section, in the order the sections first appear, the destructive ones last.
class MoreMenu extends StatelessWidget {
  const MoreMenu({super.key, required this.actions});

  final List<PageAction> actions;

  static List<PageAction> arranged(List<PageAction> actions) {
    final plain = actions.where((a) => !a.destructive);
    final sections = {for (final a in plain) a.section};
    return [for (final s in sections) ...plain.where((a) => a.section == s), ...actions.where((a) => a.destructive)];
  }

  @override
  Widget build(BuildContext context) => UMenuButton<VoidCallback>(
    tooltip: AppLocalizations.of(context).actMore,
    onSelected: (run) => run(),
    items: [
      for (final a in arranged(actions))
        UMenuItem(
          key: a.key,
          value: a.onPressed ?? () {},
          enabled: a.onPressed != null,
          icon: a.icon,
          label: a.label,
          section: a.destructive ? null : a.section,
          destructive: a.destructive,
        ),
    ],
  );
}

/// Controls of one kind behind their common name, for a page that hides none of them (the live console).
class ActionGroup extends StatelessWidget {
  const ActionGroup({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  /// Room for the longest name of the language ("Analysis"), so the groups' controls start on one line.
  static double _labelWidth(BuildContext context) => Localizations.localeOf(context).languageCode == 'zh' ? 56 : 72;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final c = context.appColors;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final name = Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: c.inkSoft)),
    );
    final controls = Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);
    // Large text leaves the controls no room beside the name.
    if (scale > 1.3) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 4), controls]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: context.ui.minTarget,
            minWidth: _labelWidth(context) * scale,
            maxWidth: _labelWidth(context) * scale,
          ),
          child: Align(alignment: AlignmentDirectional.centerStart, child: name),
        ),
        const SizedBox(width: 8),
        Expanded(child: controls),
      ],
    );
  }
}
