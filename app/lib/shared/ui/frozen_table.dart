import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'surfaces.dart';
import 'table.dart';

/// A table too large to build at once (a class by a term), as the whole body of a page: the [lead] column and the header row stay
/// in view while the cells scroll both ways, and only the cells on screen are built. For a table that fits, use [UTable].
///
/// Down the page it is an ordinary scroll view, so [head], pull to refresh, the wheel and the folding title work as on every other
/// page. Sideways all rows share one position. Every cell has a fixed size; the caller works the sizes out from its text.
///
/// Keyboard: one stop for Tab, then the arrow keys, Page Up, Page Down, Home and End go from cell to cell and Enter opens one.
class UFrozenTable extends StatefulWidget {
  const UFrozenTable({
    super.key,
    this.head,
    required this.corner,
    required this.leadWidth,
    required this.columnWidths,
    required this.headerHeight,
    required this.rowHeight,
    required this.rowCount,
    required this.header,
    required this.lead,
    required this.cell,
    required this.label,
    this.opens,
    this.onOpen,
    this.startColumn = 0,
    this.empty,
  });

  /// Above the table; it scrolls away with the page.
  final Widget? head;

  /// Over the lead column.
  final Widget corner;
  final double leadWidth;
  final List<double> columnWidths;
  final double headerHeight;
  final double rowHeight;
  final int rowCount;

  final Widget Function(BuildContext context, int column) header;
  final Widget Function(BuildContext context, int row) lead;
  final Widget Function(BuildContext context, int row, int column) cell;

  /// What a screen reader says for a cell; [row] is [headerRow] for a column's heading.
  final String Function(int row, int column) label;

  /// Whether the cells of a column (its heading included) open something; null: every one does when there is an [onOpen].
  final bool Function(int column)? opens;
  final void Function(int row, int column)? onOpen;

  /// The table opens with this column as the last one in view, and the keyboard starts on it.
  final int startColumn;

  /// Takes the place of the table while there are no rows.
  final Widget? empty;

  static const headerRow = -1;

  /// The margin of the page beside the table.
  static const margin = AppSpacing.lg;

  /// What [columnWidths] can fill beside the lead column in a page [width] wide.
  static double roomFor(double width, double leadWidth) => math.max(0, width - margin * 2 - leadWidth);

  @override
  State<UFrozenTable> createState() => _UFrozenTableState();
}

class _UFrozenTableState extends State<UFrozenTable> {
  final _rows = GlobalKey();
  ScrollController? _sideways;
  late int _row = 0;
  late int _column = widget.startColumn;
  bool _focused = false;

  /// Where each column starts, and where the last one ends.
  late List<double> _edges;
  late double _room;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(UFrozenTable old) {
    super.didUpdateWidget(old);
    _measure();
  }

  @override
  void dispose() {
    _sideways?.dispose();
    super.dispose();
  }

  void _measure() {
    var at = 0.0;
    _edges = [0, for (final w in widget.columnWidths) at += w];
    _row = _row.clamp(UFrozenTable.headerRow, math.max(0, widget.rowCount - 1));
    _column = _column.clamp(0, math.max(0, widget.columnWidths.length - 1));
  }

  bool _opens(int column) => widget.onOpen != null && (widget.opens?.call(column) ?? true);

  void _open(int row, int column) {
    // Coming back, the keyboard goes on from here.
    setState(() {
      _row = row;
      _column = column;
    });
    if (_opens(column)) widget.onOpen!(row, column);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed || keys.isShiftPressed) return KeyEventResult.ignored;
    final page = math.max(1, (_down.viewportDimension - widget.headerHeight) ~/ widget.rowHeight - 1);
    var (row, column) = (_row, _column);
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        column++;
      case LogicalKeyboardKey.arrowLeft:
        column--;
      case LogicalKeyboardKey.arrowDown:
        row++;
      case LogicalKeyboardKey.arrowUp:
        row--;
      case LogicalKeyboardKey.pageDown:
        row += page;
      case LogicalKeyboardKey.pageUp:
        row -= page;
      case LogicalKeyboardKey.home:
        column = 0;
      case LogicalKeyboardKey.end:
        column = widget.columnWidths.length - 1;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter || LogicalKeyboardKey.space:
        if (e is KeyDownEvent) _open(_row, _column);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    setState(() {
      _row = row.clamp(UFrozenTable.headerRow, widget.rowCount - 1);
      _column = column.clamp(0, widget.columnWidths.length - 1);
    });
    _reveal();
    return KeyEventResult.handled;
  }

  ScrollPosition get _down => Scrollable.of(_rows.currentContext!, axis: Axis.vertical).position;

  /// Scrolls no further than it takes to show the cell the keyboard is on.
  void _reveal() {
    void show(ScrollPosition p, double from, double to, double before, double after) {
      final least = to + after - p.viewportDimension;
      final most = from - before;
      final target = p.pixels > most ? most : (p.pixels < least ? least : p.pixels);
      if (target != p.pixels) p.jumpTo(target.clamp(p.minScrollExtent, p.maxScrollExtent));
    }

    show(_sideways!.position, _edges[_column], _edges[_column + 1], 0, 0);
    final rows = _rows.currentContext?.findRenderObject();
    if (_row < 0 || rows is! RenderSliver) return;
    final top = rows.constraints.precedingScrollExtent + _row * widget.rowHeight;
    show(_down, top, top + widget.rowHeight, widget.headerHeight, MediaQuery.paddingOf(context).bottom + UTableScrollbar.height);
  }

  void _onFocus(bool on) {
    setState(() => _focused = on);
    // After the page has scrolled to the header, which has the focus.
    if (on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focused && _rows.currentContext != null) _reveal();
      });
    }
  }

  Widget _line(BuildContext context, ViewportOffset offset, int row) {
    final c = context.appColors;
    final line = BorderSide(color: c.line, width: context.ui.lineWidth);
    final strong = BorderSide(color: c.lineStrong, width: context.ui.lineWidth);
    final heading = row == UFrozenTable.headerRow;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.raised,
        border: Border(top: heading ? line : BorderSide.none, bottom: heading ? strong : line, left: line, right: line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(border: Border(right: strong)),
            child: SizedBox(width: widget.leadWidth, child: heading ? widget.corner : widget.lead(context, row)),
          ),
          Expanded(
            child: _Cells(
              offset: offset,
              edges: _edges,
              room: _room,
              onTap: widget.onOpen == null ? null : (column) => _open(row, column),
              cell: (context, column) {
                final here = _focused && row == _row && column == _column;
                final opens = _opens(column);
                return Semantics(
                  container: true,
                  button: opens,
                  header: heading,
                  label: widget.label(row, column),
                  focused: here ? true : null,
                  excludeSemantics: true,
                  onTap: opens ? () => _open(row, column) : null,
                  child: MouseRegion(
                    cursor: opens ? SystemMouseCursors.click : MouseCursor.defer,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(border: here ? Border.all(color: c.accent, width: 2) : null),
                      child: heading ? widget.header(context, column) : widget.cell(context, row, column),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mouse = switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
      _ => false,
    };
    return LayoutBuilder(
      builder: (context, box) {
        final room = UFrozenTable.roomFor(box.maxWidth, widget.leadWidth);
        // A narrow table ends with its last column.
        _room = math.min(room, _edges.last);
        final side = EdgeInsets.only(left: UFrozenTable.margin, right: UFrozenTable.margin + room - _room);
        final most = math.max(0.0, _edges.last - _room);
        final sideways = _sideways ??= ScrollController(
          initialScrollOffset: (_edges[math.min(widget.startColumn + 1, _edges.length - 1)] - _room).clamp(0, most),
          keepScrollOffset: false,
        );
        // Not for a fraction of a pixel that dividing the width among the columns leaves over.
        final bar = mouse && widget.rowCount > 0 && most > 1;
        return Stack(
          children: [
            Scrollable(
              axisDirection: AxisDirection.right,
              controller: sideways,
              physics: const ClampingScrollPhysics(),
              // Its bar is the one below.
              scrollBehavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              viewportBuilder: (context, offset) => _Sideways(
                offset: offset,
                room: _room,
                content: _edges.last,
                child: UHeadBody(
                  head: widget.head,
                  slivers: widget.rowCount == 0
                      ? [?widget.empty]
                      : [
                          PinnedHeaderSliver(
                            // The header is always there, so the keyboard's stop is; the cells come and go.
                            child: Focus(
                              includeSemantics: false,
                              onKeyEvent: _onKey,
                              onFocusChange: _onFocus,
                              child: SelectionContainer.disabled(
                                child: ColoredBox(
                                  color: context.appColors.paper,
                                  child: Padding(
                                    padding: side,
                                    child: SizedBox(height: widget.headerHeight, child: _line(context, offset, UFrozenTable.headerRow)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: side,
                            sliver: SliverFixedExtentList.builder(
                              key: _rows,
                              itemExtent: widget.rowHeight,
                              itemCount: widget.rowCount,
                              itemBuilder: (context, row) => SelectionContainer.disabled(child: _line(context, offset, row)),
                            ),
                          ),
                          // Clear of the last row.
                          SliverPadding(padding: EdgeInsets.only(bottom: bar ? UTableScrollbar.height * 2 : AppSpacing.lg)),
                        ],
                ),
              ),
            ),
            if (bar)
              Positioned(
                left: UFrozenTable.margin + widget.leadWidth,
                right: UFrozenTable.margin,
                bottom: MediaQuery.paddingOf(context).bottom,
                height: UTableScrollbar.height,
                child: UTableScrollbar(scroll: sideways),
              ),
          ],
        );
      },
    );
  }
}

/// The cells of one row, of which only those in view (and one more on each side) are built.
class _Cells extends StatefulWidget {
  const _Cells({required this.offset, required this.edges, required this.room, required this.cell, required this.onTap});

  final ViewportOffset offset;
  final List<double> edges;
  final double room;
  final Widget Function(BuildContext context, int column) cell;
  final ValueChanged<int>? onTap;

  @override
  State<_Cells> createState() => _CellsState();
}

class _CellsState extends State<_Cells> {
  late (int, int) _range;

  /// The first column to build and the one after the last.
  (int, int) _inView() {
    final edges = widget.edges;
    final count = edges.length - 1;
    if (count == 0) return (0, 0);
    final from = widget.offset.pixels.clamp(0.0, math.max(0.0, edges.last - widget.room)).toDouble();
    final first = _columnAt(from);
    var end = first;
    while (end < count && edges[end] < from + widget.room) {
      end++;
    }
    return (math.max(0, first - 1), math.min(count, end + 1));
  }

  int _columnAt(double x) {
    var column = 0;
    while (column < widget.edges.length - 2 && widget.edges[column + 1] <= x) {
      column++;
    }
    return column;
  }

  void _onScroll() {
    final now = _inView();
    if (now != _range) setState(() => _range = now);
  }

  @override
  void initState() {
    super.initState();
    widget.offset.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(_Cells old) {
    super.didUpdateWidget(old);
    if (old.offset == widget.offset) return;
    old.offset.removeListener(_onScroll);
    widget.offset.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.offset.removeListener(_onScroll);
    super.dispose();
  }

  void _onTapUp(TapUpDetails d) {
    final x = d.localPosition.dx + widget.offset.pixels;
    if (x < widget.edges.last) widget.onTap!(_columnAt(x));
  }

  @override
  Widget build(BuildContext context) {
    final (first, end) = _range = _inView();
    // One detector for the row, not one for each cell.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTapUp: widget.onTap == null ? null : _onTapUp,
      child: _CellRow(
        offset: widget.offset,
        edges: widget.edges,
        first: first,
        children: [for (var i = first; i < end; i++) KeyedSubtree(key: ValueKey(i), child: widget.cell(context, i))],
      ),
    );
  }
}

/// Lays the columns from [first] on side by side and paints them moved by [offset]: scrolling sideways lays nothing out.
class _CellRow extends MultiChildRenderObjectWidget {
  const _CellRow({required this.offset, required this.edges, required this.first, required super.children});

  final ViewportOffset offset;
  final List<double> edges;
  final int first;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCellRow(offset, edges, first);

  @override
  void updateRenderObject(BuildContext context, _RenderCellRow renderObject) => renderObject
    ..offset = offset
    ..place(edges, first);
}

class _CellParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderCellRow extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _CellParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _CellParentData> {
  _RenderCellRow(this._offset, this._edges, this._first);

  ViewportOffset _offset;
  set offset(ViewportOffset v) {
    if (v == _offset) return;
    if (attached) _offset.removeListener(_moved);
    _offset = v;
    if (attached) _offset.addListener(_moved);
    _moved();
  }

  List<double> _edges;
  int _first;
  void place(List<double> edges, int first) {
    if (identical(edges, _edges) && first == _first) return;
    _edges = edges;
    _first = first;
    markNeedsLayout();
  }

  final _clip = LayerHandle<ClipRectLayer>();

  void _moved() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _offset.addListener(_moved);
  }

  @override
  void detach() {
    _offset.removeListener(_moved);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CellParentData) child.parentData = _CellParentData();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    var column = _first;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(BoxConstraints.tightFor(width: _edges[column + 1] - _edges[column], height: size.height));
      (child.parentData! as _CellParentData).offset = Offset(_edges[column], 0);
      column++;
    }
  }

  Offset get _shift => Offset(-_offset.pixels, 0);

  @override
  void paint(PaintingContext context, Offset offset) {
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => defaultPaint(context, offset + _shift),
      oldLayer: _clip.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => result.addWithPaintOffset(
    offset: _shift,
    position: position,
    hitTest: (result, position) => defaultHitTestChildren(result, position: position),
  );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = (child.parentData! as _CellParentData).offset + _shift;
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  Rect describeApproximatePaintClip(RenderObject child) => Offset.zero & size;

  /// A screen reader goes to a cell that is partly out of view: bring it in, then let the page do the same.
  @override
  void showOnScreen({RenderObject? descendant, Rect? rect, Duration duration = Duration.zero, Curve curve = Curves.ease}) {
    if (descendant == null) return super.showOnScreen(rect: rect, duration: duration, curve: curve);
    final at = MatrixUtils.transformRect(descendant.getTransformTo(this), rect ?? descendant.paintBounds);
    final by = at.left < 0 ? at.left : math.max(0.0, math.min(at.right - size.width, at.left));
    if (by != 0) _offset.moveTo(_offset.pixels + by, duration: duration, curve: curve);
    super.showOnScreen(descendant: this, rect: at.shift(Offset(-by, 0)), duration: duration, curve: curve);
  }
}

/// Tells the sideways scroll position how much there is to scroll. The rows move themselves ([_CellRow]).
class _Sideways extends SingleChildRenderObjectWidget {
  const _Sideways({required this.offset, required this.room, required this.content, required super.child});

  final ViewportOffset offset;
  final double room;
  final double content;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSideways(offset, room, content);

  @override
  void updateRenderObject(BuildContext context, _RenderSideways renderObject) => renderObject.update(offset, room, content);
}

/// A viewport to those who look for one: without it they would take the next one outside for that of the sideways position.
class _RenderSideways extends RenderProxyBox implements RenderAbstractViewport {
  _RenderSideways(this._offset, this._room, this._content);

  ViewportOffset _offset;
  double _room;
  double _content;

  void update(ViewportOffset offset, double room, double content) {
    if (offset == _offset && room == _room && content == _content) return;
    _offset = offset;
    _room = room;
    _content = content;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    _offset.applyViewportDimension(_room);
    // False: the position had to be corrected, and is asked again.
    for (var tries = 0; tries < 10; tries++) {
      if (_offset.applyContentDimensions(0, math.max(0, _content - _room))) break;
    }
  }

  /// Stays where it is: what is asked for from outside (a focused field above the table) is as wide as the page.
  @override
  RevealedOffset getOffsetToReveal(RenderObject target, double alignment, {Rect? rect, Axis? axis}) =>
      RevealedOffset(offset: _offset.pixels, rect: rect ?? target.paintBounds);
}
