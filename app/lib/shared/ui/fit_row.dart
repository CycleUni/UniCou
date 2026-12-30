import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Controls side by side that never break a label over two lines: equally wide while every one fits its share, as wide as each
/// needs when only the whole row fits, and otherwise a row that slides sideways. It fills the width it is given; a sliding row
/// goes on through the padding around it to the edge of the screen (or card), where it is seen to go on.
/// [UFitRow.stack] is for a few main buttons in a pane, whose edge would only look like a cut: equally wide side by side, or
/// each over the whole width under the other.
class UFitRow extends StatelessWidget {
  const UFitRow({super.key, this.spacing = 8, this.bleed = true, this.frame, required this.children}) : _stack = false;

  const UFitRow.stack({super.key, this.spacing = 8, required this.children}) : _stack = true, bleed = true, frame = null;

  final bool _stack;

  /// False where something stands right beside the row.
  final bool bleed;

  /// Drawn around the controls and sliding with them.
  final Widget Function(Widget row)? frame;

  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final row = _FitRow(available: box.maxWidth.isFinite ? box.maxWidth : 0, spacing: spacing, stack: _stack, children: children);
      if (_stack) return row;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: bleed ? Clip.none : Clip.hardEdge,
        child: frame?.call(row) ?? row,
      );
    },
  );
}

/// Scrolls the row around it so that [child] is on screen when it becomes the chosen one ([when]).
class UInView extends StatefulWidget {
  const UInView({super.key, required this.when, required this.child});

  final bool when;
  final Widget child;

  @override
  State<UInView> createState() => _UInViewState();
}

class _UInViewState extends State<UInView> {
  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didUpdateWidget(UInView old) {
    super.didUpdateWidget(old);
    if (!old.when) _show();
  }

  void _show() {
    if (!widget.when) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final row = Scrollable.maybeOf(context, axis: Axis.horizontal);
      final box = context.findRenderObject();
      // Only this row: Scrollable.ensureVisible would also scroll the page around it.
      if (row != null && box != null) row.position.ensureVisible(box, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _FitRow extends MultiChildRenderObjectWidget {
  const _FitRow({required this.available, required this.spacing, required this.stack, required super.children});

  final double available;
  final double spacing;
  final bool stack;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFitRow(available, spacing, stack);

  @override
  void updateRenderObject(BuildContext context, _RenderFitRow renderObject) => renderObject
    ..available = available
    ..spacing = spacing
    ..stack = stack;
}

class _FitRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFitRow extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _FitRowParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _FitRowParentData> {
  _RenderFitRow(this._available, this._spacing, this._stack);

  double _available;
  set available(double v) {
    if (v == _available) return;
    _available = v;
    markNeedsLayout();
  }

  double _spacing;
  set spacing(double v) {
    if (v == _spacing) return;
    _spacing = v;
    markNeedsLayout();
  }

  bool _stack;
  set stack(bool v) {
    if (v == _stack) return;
    _stack = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitRowParentData) child.parentData = _FitRowParentData();
  }

  List<double> _widths() {
    final need = [for (final c in getChildrenAsList()) c.getMaxIntrinsicWidth(double.infinity).ceilToDouble()];
    if (need.isEmpty) return need;
    final room = _available - _spacing * (need.length - 1);
    final share = room / need.length;
    if (need.every((w) => w <= share)) return List.filled(need.length, share);
    if (_stack) return List.filled(need.length, _available);
    final spare = math.max(0.0, room - need.fold(0.0, (a, b) => a + b)) / need.length;
    return [for (final w in need) w + spare];
  }

  /// Under each other: every control has the whole width, though there are several.
  bool _under(List<double> widths) => _stack && widths.length > 1 && widths.first >= _available;

  /// Every control as tall as the tallest.
  (List<double>, Size) _measure() {
    final widths = _widths();
    var height = 0.0;
    for (final (i, c) in getChildrenAsList().indexed) {
      height = math.max(height, c.getMaxIntrinsicHeight(widths[i]));
    }
    if (_under(widths)) return (widths, Size(_available, height * widths.length + _spacing * (widths.length - 1)));
    final width = widths.isEmpty ? 0.0 : widths.fold(0.0, (a, b) => a + b) + _spacing * (widths.length - 1);
    return (widths, Size(width, height));
  }

  @override
  double computeMinIntrinsicWidth(double height) => _measure().$2.width;
  @override
  double computeMaxIntrinsicWidth(double height) => _measure().$2.width;
  @override
  double computeMinIntrinsicHeight(double width) => _measure().$2.height;
  @override
  double computeMaxIntrinsicHeight(double width) => _measure().$2.height;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(_measure().$2);

  @override
  void performLayout() {
    final (widths, natural) = _measure();
    size = constraints.constrain(natural);
    final under = _under(widths);
    final height = under ? (natural.height - _spacing * (widths.length - 1)) / widths.length : size.height;
    var at = Offset.zero;
    for (final (i, c) in getChildrenAsList().indexed) {
      c.layout(BoxConstraints.tightFor(width: widths[i], height: height));
      (c.parentData! as _FitRowParentData).offset = at;
      at += under ? Offset(0, height + _spacing) : Offset(widths[i] + _spacing, 0);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}
