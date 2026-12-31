import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import 'surfaces.dart';
import 'tappable.dart';

/// A column of a [UTable]. [numeric] right-aligns it; [onSort] makes the heading a sort toggle
/// (called with the column index and the new direction).
class UColumn {
  const UColumn({required this.label, this.numeric = false, this.onSort, this.tooltip, this.width});

  /// Seat number and student open many tables: at these widths they stand in the same place in each of them, so that going from one
  /// tab to the next moves nothing.
  static const seatWidth = 104.0;
  static const studentWidth = 264.0;

  final String label;
  final bool numeric;
  final void Function(int column, bool ascending)? onSort;
  final String? tooltip;

  /// On a desktop window the column is this wide (wider only for a longer text) and the others share the rest. Where that would cut
  /// off the last columns it is narrower, down to its text. Null: an equal share.
  final double? width;
}

/// A row of a [UTable].
class URowData {
  const URowData({required this.cells, this.key, this.onTap, this.highlight = false});

  final List<Widget> cells;
  final LocalKey? key;
  final VoidCallback? onTap;

  /// Brick-soft ground (needs attention).
  final bool highlight;
}

/// A ruled table inside a rounded object-card frame: a bold heading row over hairline-separated
/// rows; wide tables scroll sideways inside the frame, on a desktop with a bar for the mouse. Tabular data (grades, rosters) keeps its
/// grid — only the outer frame joins the object language.
class UTable extends StatelessWidget {
  const UTable({
    super.key,
    required this.columns,
    required this.rows,
    this.sortColumn,
    this.sortAscending = true,
    this.columnSpacing = 24,
    this.horizontalMargin = 16,
  });

  final List<UColumn> columns;
  final List<URowData> rows;
  final int? sortColumn;
  final bool sortAscending;
  final double columnSpacing;
  final double horizontalMargin;

  /// How far the hover ground of a sortable heading reaches beyond its label.
  static const _ground = 4.0;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final text = Theme.of(context).textTheme;
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final fixed = WindowSize.of(context) == WindowSize.large && columns.any((c) => c.width != null);
    EdgeInsets pad(int i) => EdgeInsetsDirectional.only(
      start: i == 0 ? horizontalMargin : columnSpacing / 2,
      end: i == columns.length - 1 ? horizontalMargin : columnSpacing / 2,
    ).resolve(Directionality.of(context));
    Widget cell(int i, Widget child, {double outset = 0}) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.ui.minTarget),
      child: Padding(
        padding: pad(i) - (columns[i].numeric == ltr ? EdgeInsets.only(right: outset) : EdgeInsets.only(left: outset)),
        child: Align(
          alignment: columns[i].numeric ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
          widthFactor: 1,
          child: child,
        ),
      ),
    );
    Widget heading(int i) {
      final col = columns[i];
      final sorted = sortColumn == i;
      final label = Text(col.label, style: text.labelLarge!.tinted(sorted ? c.accent : c.inkSoft));
      final arrow = Icon(
        sortAscending ? AppIcons.arrowUp : AppIcons.arrowDown,
        size: AppIconSize.xs,
        color: sorted ? c.accent : Colors.transparent,
      );
      final face = Row(
        mainAxisSize: MainAxisSize.min,
        children: col.numeric ? [arrow, const SizedBox(width: 2), label] : [label, const SizedBox(width: 2), arrow],
      );
      final body = col.onSort == null
          ? face
          : UTappable(
              onTap: () => col.onSort!(i, sorted ? !sortAscending : true),
              tooltip: col.tooltip,
              builder: (_, s) {
                final pressed = s.contains(WidgetState.pressed);
                final active = pressed || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
                final ground = DecoratedBox(
                  decoration: BoxDecoration(
                    color: pressed ? uPressedGround(c.accentSoft, c.ink) : (active ? c.accentSoft : Colors.transparent),
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _ground, vertical: 2),
                    child: face,
                  ),
                );
                return s.contains(WidgetState.focused) ? UFocusRing(child: ground) : ground;
              },
            );
      // The label stands exactly over the cells: only the ground under the pointer goes further out.
      return cell(i, body, outset: col.onSort == null ? 0 : _ground);
    }

    return UObjectCard(
      child: _Sideways(
        child: Table(
          defaultColumnWidth: _TextColumnWidth(flex: fixed ? 1 : null),
          columnWidths: {
            if (fixed)
              for (final (i, col) in columns.indexed)
                if (col.width case final w?) i: _PreferredColumnWidth(w),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.lineStrong, width: lw),
                ),
              ),
              children: [for (var i = 0; i < columns.length; i++) heading(i)],
            ),
            for (final r in rows)
              TableRow(
                key: r.key,
                decoration: BoxDecoration(
                  color: r.highlight ? c.brickSoft : null,
                  border: Border(
                    bottom: BorderSide(color: c.line, width: lw),
                  ),
                ),
                children: [
                  for (var i = 0; i < columns.length; i++)
                    r.onTap == null
                        ? DefaultTextStyle(style: text.bodyMedium!.tinted(c.ink), child: cell(i, r.cells[i]))
                        : TableRowInkless(
                            onTap: r.onTap!,
                            child: DefaultTextStyle(style: text.bodyMedium!.tinted(c.ink), child: cell(i, r.cells[i])),
                          ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// As wide as the longest cell; never narrower, so that no text breaks into a second line.
class _TextColumnWidth extends IntrinsicColumnWidth {
  const _TextColumnWidth({super.flex});

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) => maxIntrinsicWidth(cells, containerWidth);
}

/// [width], or as wide as the longest cell: more where that is longer, less where the table has no room.
class _PreferredColumnWidth extends _TextColumnWidth {
  const _PreferredColumnWidth(this.width);
  final double width;

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      math.max(width, super.maxIntrinsicWidth(cells, containerWidth));

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) => super.maxIntrinsicWidth(cells, containerWidth);
}

/// Lays its child out exactly [room] wide, or as wide as the child has to be. A [Table] in a sideways scroll view has no width
/// limit and would never narrow a column.
class _FitWidth extends SingleChildRenderObjectWidget {
  const _FitWidth({required this.room, required super.child});
  final double room;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFitWidth(room);

  @override
  void updateRenderObject(BuildContext context, _RenderFitWidth renderObject) => renderObject.room = room;
}

class _RenderFitWidth extends RenderProxyBox {
  _RenderFitWidth(this._room);

  double _room;
  set room(double value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  BoxConstraints _inner(BoxConstraints constraints) =>
      constraints.tighten(width: math.max(_room, child!.getMinIntrinsicWidth(double.infinity)));

  @override
  Size computeDryLayout(BoxConstraints constraints) => child!.getDryLayout(_inner(constraints));

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => child!.getDryBaseline(_inner(constraints), baseline);

  @override
  void performLayout() {
    child!.layout(_inner(constraints), parentUsesSize: true);
    size = child!.size;
  }
}

/// Scrolls a table sideways. On a computer, while columns are cut off, [UTableScrollbar] shows along its lower edge, or along
/// the lower edge of the page while the table goes on below it. It has room of its own under the last row.
class _Sideways extends StatefulWidget {
  const _Sideways({required this.child});
  final Widget child;

  @override
  State<_Sideways> createState() => _SidewaysState();
}

class _SidewaysState extends State<_Sideways> {
  final _scroll = ScrollController();
  bool _cutOff = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetricsNotification n) {
    // Not for a fraction of a pixel that dividing the width among the columns leaves over.
    final cutOff = n.depth == 0 && n.metrics.maxScrollExtent > 1;
    if (n.depth == 0 && cutOff != _cutOff) setState(() => _cutOff = cutOff);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final mouse = switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
      _ => false,
    };
    // A table narrower than its frame shares the room out between the columns.
    final view = LayoutBuilder(
      builder: (_, box) => SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        child: _FitWidth(room: box.hasBoundedWidth ? box.maxWidth : 0, child: widget.child),
      ),
    );
    if (!mouse) return view;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: _cutOff ? UTableScrollbar.height : 0),
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onMetrics,
            // The platform's own bar lies over the last row and fades away.
            child: ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: view),
          ),
        ),
        if (_cutOff)
          Positioned.fill(
            child: Flow(
              delegate: _StayInView(
                table: context,
                page: Scrollable.maybeOf(context, axis: Axis.vertical),
                window: MediaQuery.sizeOf(context),
                covered: MediaQuery.paddingOf(context).bottom,
                heading: context.ui.minTarget,
              ),
              children: [UTableScrollbar(scroll: _scroll)],
            ),
          ),
      ],
    );
  }
}

/// Places the bar while painting, when the page's scroll position is known: at the end of the table, or at the end of
/// what the page shows of it.
class _StayInView extends FlowDelegate {
  _StayInView({required this.table, required this.page, required this.window, required this.covered, required this.heading})
    : super(repaint: page?.position);

  final BuildContext table;
  final ScrollableState? page;

  /// Another window size: place it again.
  final Size window;

  /// What lies over the bottom of the page (a docked notice, the phone's bar).
  final double covered;

  /// The bar never covers the heading row.
  final double heading;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth, height: UTableScrollbar.height);

  @override
  void paintChildren(FlowPaintingContext context) {
    var y = context.size.height - UTableScrollbar.height;
    final box = table.findRenderObject();
    final view = page?.context.findRenderObject();
    if (box is RenderBox && view is RenderBox) {
      final shown = view.size.height - covered - box.localToGlobal(Offset.zero, ancestor: view).dy - UTableScrollbar.height;
      if (shown < y) y = shown < heading ? heading : shown;
    }
    context.paintChild(0, transform: Matrix4.translationValues(0, y, 0));
  }

  @override
  bool shouldRepaint(_StayInView old) =>
      old.page != page || old.window != window || old.covered != covered || old.heading != heading || old.table != table;
}

/// The sideways scroll bar of a table: drag it, click beside the thumb for a page, or focus it and use Left, Right, Page Up,
/// Page Down, Home and End. Screen readers scroll the table itself, so it is not theirs.
class UTableScrollbar extends StatefulWidget {
  const UTableScrollbar({required this.scroll}) : super(key: const ValueKey('table-scrollbar'));
  final ScrollController scroll;

  static const height = 16.0;

  @override
  State<UTableScrollbar> createState() => _UTableScrollbarState();
}

class _UTableScrollbarState extends State<UTableScrollbar> {
  bool _hover = false;
  bool _focus = false;
  bool _drag = false;

  ScrollPosition get _at => widget.scroll.position;

  void _to(double pixels) => widget.scroll.jumpTo(pixels.clamp(_at.minScrollExtent, _at.maxScrollExtent));

  double get _page => _at.viewportDimension * 0.8;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed || keys.isShiftPressed) return KeyEventResult.ignored;
    final forward = _at.axisDirection == AxisDirection.right ? 1 : -1;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _to(_at.pixels + 60 * forward);
      case LogicalKeyboardKey.arrowLeft:
        _to(_at.pixels - 60 * forward);
      case LogicalKeyboardKey.pageDown:
        _to(_at.pixels + _page);
      case LogicalKeyboardKey.pageUp:
        _to(_at.pixels - _page);
      case LogicalKeyboardKey.home:
        _to(_at.minScrollExtent);
      case LogicalKeyboardKey.end:
        _to(_at.maxScrollExtent);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Focus(
      includeSemantics: false,
      onKeyEvent: _onKey,
      onFocusChange: (v) => setState(() => _focus = v),
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (d) {
              final thumb = _Thumb.of(_at, box.maxWidth);
              final beside = d.localPosition.dx < thumb.left ? -1 : (d.localPosition.dx > thumb.right ? 1 : 0);
              _to(_at.pixels + beside * _page * (_at.axisDirection == AxisDirection.right ? 1 : -1));
            },
            onHorizontalDragStart: (_) => setState(() => _drag = true),
            onHorizontalDragUpdate: (d) => _to(_at.pixels + d.delta.dx * _Thumb.of(_at, box.maxWidth).perPixel),
            onHorizontalDragEnd: (_) => setState(() => _drag = false),
            onHorizontalDragCancel: () => setState(() => _drag = false),
            child: CustomPaint(
              size: Size(box.maxWidth, UTableScrollbar.height),
              painter: _ThumbPainter(
                scroll: widget.scroll,
                ground: c.raised,
                rule: c.line,
                ruleWidth: context.ui.lineWidth,
                thumb: _drag || _hover || _focus ? c.inkSoft : c.muted,
                ring: _focus ? c.accent : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the thumb of a bar [width] wide is; [perPixel]: how far the columns move for one pixel of it.
class _Thumb {
  const _Thumb(this.left, this.right, this.perPixel);

  factory _Thumb.of(ScrollPosition at, double width) {
    const inset = 4.0;
    final track = width - inset * 2;
    final max = at.maxScrollExtent;
    final size = (track * at.viewportDimension / (at.viewportDimension + max)).clamp(32.0, track);
    final room = track - size;
    final along = max <= 0 ? 0.0 : (at.pixels / max).clamp(0.0, 1.0) * room;
    final ltr = at.axisDirection == AxisDirection.right;
    final left = inset + (ltr ? along : room - along);
    return _Thumb(left, left + size, room <= 0 ? 0 : (ltr ? max / room : -max / room));
  }

  final double left;
  final double right;
  final double perPixel;
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter({
    required this.scroll,
    required this.ground,
    required this.rule,
    required this.ruleWidth,
    required this.thumb,
    required this.ring,
  }) : super(repaint: scroll);

  final ScrollController scroll;
  final Color ground;
  final Color rule;
  final double ruleWidth;
  final Color thumb;
  final Color? ring;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = ground)
      ..drawRect(Offset.zero & Size(size.width, ruleWidth), Paint()..color = rule);
    if (!scroll.hasClients) return;
    final at = _Thumb.of(scroll.position, size.width);
    final face = RRect.fromLTRBR(at.left, 5, at.right, size.height - 4, const Radius.circular(4));
    canvas.drawRRect(face, Paint()..color = thumb);
    if (ring case final c?) {
      canvas.drawRRect(
        face.inflate(2.5),
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_ThumbPainter old) =>
      old.scroll != scroll ||
      old.ground != ground ||
      old.rule != rule ||
      old.ruleWidth != ruleWidth ||
      old.thumb != thumb ||
      old.ring != ring;
}

/// A tappable table cell without ink (each cell of a tappable row forwards to the row's action).
class TableRowInkless extends StatelessWidget {
  const TableRowInkless({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => UTappable(onTap: onTap, builder: (_, _) => child);
}
