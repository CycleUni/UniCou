import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';

/// Where the viewer's own dot stands in a [ClassDots] field.
enum MyDot {
  /// Not in yet: an open ring in [AppPalette.you].
  waiting,

  /// In: the ring with a core.
  counted,
}

enum _Mark { open, full, late, mineOpen, mine }

/// The class as a field of dots, one a person: an open ring until they are in, then full. It says how many, never who: the
/// dots fill in an order drawn from [seed], the same on every screen of the class, not in the order people came. Without
/// [scatter] they fill from the start, as a small figure that is read at a glance.
///
/// The viewer's own dot ([me]) keeps its place, drawn from [mySeed]. It is the only thing on the page in [AppPalette.you],
/// and has a shape of its own (a core in a ring), so it can be found without the colour.
///
/// Drawn only; the figure stands next to it as text, which is what a screen reader reads.
class ClassDots extends StatefulWidget {
  const ClassDots({
    super.key,
    required this.total,
    required this.filled,
    required this.seed,
    this.late = 0,
    this.me,
    this.mySeed = '',
    this.scatter = true,
    this.maxDot = 16,
    this.maxHeight = 120,
  });

  final int total;

  /// How many are in, the viewer and the [late] ones included.
  final int filled;

  /// Of [filled], how many came late: these are drawn in the warning colour.
  final int late;
  final String seed;
  final MyDot? me;
  final String mySeed;
  final bool scatter;
  final double maxDot;

  /// The dots get smaller until the whole class fits in this height, so one dot stays one person in a class of any size.
  final double maxHeight;

  @override
  State<ClassDots> createState() => _ClassDotsState();
}

class _ClassDotsState extends State<ClassDots> with SingleTickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(vsync: this, duration: AppMotion.slow, value: 1);
  late Uint8List _marks = _marksOf(widget);
  late Uint8List _before = _marks;

  static Uint8List _marksOf(ClassDots w) {
    final n = math.max(w.total, w.filled);
    final marks = Uint8List(n);
    if (n == 0) return marks;
    final mineAt = w.me == null ? -1 : _hash('${w.seed}/${w.mySeed}') % n;
    // The count may be a moment behind the viewer's own answer: their dot is full all the same.
    var left = math.max(0, w.filled - (w.me == MyDot.counted ? 1 : 0));
    final order = List<int>.generate(n, (i) => i);
    if (w.scatter) order.shuffle(math.Random(_hash(w.seed)));
    for (final i in order) {
      if (i == mineAt || left == 0) continue;
      marks[i] = (left <= w.late ? _Mark.late : _Mark.full).index;
      left--;
    }
    if (mineAt >= 0) marks[mineAt] = (w.me == MyDot.counted ? _Mark.mine : _Mark.mineOpen).index;
    return marks;
  }

  @override
  void didUpdateWidget(ClassDots old) {
    super.didUpdateWidget(old);
    final next = _marksOf(widget);
    if (listEquals(next, _marks)) return;
    _before = _marks;
    _marks = next;
    if (_before.length != next.length || MediaQuery.disableAnimationsOf(context)) {
      _before = next;
      _fill.value = 1;
    } else {
      _fill.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AnimatedBuilder(
      animation: _fill,
      builder: (context, _) => _Dots(
        marks: _marks,
        before: _before,
        t: AppMotion.curve.transform(_fill.value),
        fitFor: _marks.length,
        even: true,
        gap: 0.45,
        maxDot: widget.maxDot,
        maxHeight: widget.maxHeight,
        colors: context.appColors,
      ),
    ),
  );
}

/// The votes of one option as dots, one a vote, all the same size across the options ([most] is the largest count among them).
/// When they first appear they gather from where the class was standing ([ClassDots]) into their rows.
class VoteDots extends StatefulWidget {
  const VoteDots({
    super.key,
    required this.count,
    required this.most,
    this.mine = false,
    this.color,
    this.maxDot = 12,
    this.maxHeight = 44,
    this.gather = true,
  });

  final int count;
  final int most;

  /// One of them is the viewer's: the last, in their own mark.
  final bool mine;
  final Color? color;
  final double maxDot;
  final double maxHeight;
  final bool gather;

  @override
  State<VoteDots> createState() => _VoteDotsState();
}

class _VoteDotsState extends State<VoteDots> with SingleTickerProviderStateMixin {
  late final AnimationController _come = AnimationController(vsync: this, duration: AppMotion.gather);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_come.isDismissed) {
      if (!widget.gather || MediaQuery.disableAnimationsOf(context)) {
        _come.value = 1;
      } else {
        _come.forward();
      }
    }
  }

  @override
  void dispose() {
    _come.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final marks = Uint8List(widget.count)..fillRange(0, widget.count, _Mark.full.index);
    if (widget.mine && marks.isNotEmpty) marks[marks.length - 1] = _Mark.mine.index;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _come,
        builder: (context, _) => _Dots(
          marks: marks,
          before: marks,
          t: 1,
          gathered: _come.value,
          fitFor: math.max(widget.most, widget.count),
          even: false,
          gap: 0.35,
          maxDot: widget.maxDot,
          maxHeight: widget.maxHeight,
          colors: context.appColors,
          full: widget.color,
        ),
      ),
    );
  }
}

/// FNV-1a: the same on every platform and in every run, which [String.hashCode] is not.
int _hash(String s) {
  var h = 0x811c9dc5;
  for (final u in s.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0xffffffff;
  }
  return h & 0x7fffffff;
}

/// A render box, not a LayoutBuilder: rows that ask for their intrinsic height hold these too.
class _Dots extends LeafRenderObjectWidget {
  const _Dots({
    required this.marks,
    required this.before,
    required this.t,
    required this.fitFor,
    required this.even,
    required this.gap,
    required this.maxDot,
    required this.maxHeight,
    required this.colors,
    this.gathered = 1,
    this.full,
  });

  final Uint8List marks;
  final Uint8List before;
  final double t;
  final double gathered;
  final int fitFor;

  /// The last row is about as long as the others.
  final bool even;

  /// Between the dots, as a share of a dot.
  final double gap;
  final double maxDot;
  final double maxHeight;
  final AppColors colors;
  final Color? full;

  @override
  _RenderDots createRenderObject(BuildContext context) => _RenderDots(this);

  @override
  void updateRenderObject(BuildContext context, _RenderDots renderObject) => renderObject.spec = this;
}

class _RenderDots extends RenderBox {
  _RenderDots(this._spec);

  _Dots _spec;
  set spec(_Dots v) {
    final old = _spec;
    _spec = v;
    if (old.marks.length != v.marks.length || old.fitFor != v.fitFor || old.maxDot != v.maxDot || old.maxHeight != v.maxHeight) {
      markNeedsLayout();
    } else {
      markNeedsPaint();
    }
  }

  static const _smallest = 2.0;

  /// The largest dots with which [_Dots.fitFor] of them fit, and how many go in a row.
  ({double dot, int columns}) _grid(double width) {
    final n = math.max(1, _spec.fitFor);
    var dot = _spec.maxDot;
    while (true) {
      final step = dot * (1 + _spec.gap);
      final columns = math.max(1, ((width + dot * _spec.gap) / step).floor());
      final rows = (n / columns).ceil();
      if (rows * step - dot * _spec.gap <= _spec.maxHeight || dot <= _smallest) {
        return (dot: dot, columns: _spec.even ? (n / rows).ceil() : columns);
      }
      dot = math.max(_smallest, dot - 0.5);
    }
  }

  double _heightFor(double width) {
    final g = _grid(width);
    final rows = math.max(1, (_spec.marks.length / g.columns).ceil());
    return rows * g.dot * (1 + _spec.gap) - g.dot * _spec.gap;
  }

  double _naturalWidth() => _spec.fitFor * _spec.maxDot * (1 + _spec.gap);

  @override
  double computeMinIntrinsicWidth(double height) => _spec.maxDot;
  @override
  double computeMaxIntrinsicWidth(double height) => _naturalWidth();
  @override
  double computeMinIntrinsicHeight(double width) => _heightFor(width.isFinite ? width : _naturalWidth());
  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : _naturalWidth();
    return constraints.constrain(Size(width, _heightFor(width)));
  }

  @override
  void performLayout() => size = computeDryLayout(constraints);

  @override
  void paint(PaintingContext context, Offset offset) {
    final g = _grid(size.width);
    final canvas = context.canvas;
    final c = _spec.colors;
    final step = g.dot * (1 + _spec.gap);
    // A field of several rows reaches from edge to edge, like the text above and below it; the dots never drift far apart.
    final across = _spec.even && g.columns > 1 && _spec.marks.length > g.columns
        ? math.min(step * 1.35, (size.width - g.dot) / (g.columns - 1))
        : step;
    final r = g.dot / 2;
    final line = math.max(1.0, g.dot * 0.09);
    final open = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = line
      ..color = c.lineStrong;
    final mineLine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, g.dot * 0.16)
      ..color = c.you;
    final fill = Paint();
    final n = _spec.marks.length;
    for (var i = 0; i < n; i++) {
      var at = offset + Offset(r + (i % g.columns) * across, r + (i ~/ g.columns) * step);
      var seen = 1.0;
      if (_spec.gathered < 1) {
        // Each dot sets out from its own place in a loose field below, a little after the one before it.
        final late = 0.35 * i / n;
        final t = Curves.easeInOutCubic.transform(((_spec.gathered - late) / 0.65).clamp(0.0, 1.0));
        final random = math.Random(i * 7919 + n);
        final from = offset + Offset(random.nextDouble() * size.width, g.dot * (3 + random.nextDouble() * 6));
        at = Offset.lerp(from, at, t)!;
        // Faint on the way: they cross text.
        seen = 0.3 + 0.7 * t;
      }
      final mark = _Mark.values[_spec.marks[i]];
      final before = _Mark.values[_spec.before[i]];
      // What was open a moment ago grows from its middle.
      final grown = mark == before ? 1.0 : _spec.t;
      switch (mark) {
        case _Mark.open:
          canvas.drawCircle(at, r - line / 2, open);
        case _Mark.full:
        case _Mark.late:
          if (grown < 1) canvas.drawCircle(at, r - line / 2, open);
          canvas.drawCircle(at, r * grown, fill..color = (mark == _Mark.late ? c.warning : (_spec.full ?? c.ink)).withValues(alpha: seen));
        case _Mark.mineOpen:
          canvas.drawCircle(at, r - mineLine.strokeWidth / 2, mineLine);
        case _Mark.mine:
          canvas.drawCircle(at, r - mineLine.strokeWidth / 2, mineLine);
          canvas.drawCircle(at, math.max(0, r - mineLine.strokeWidth * 1.9) * grown, fill..color = c.you);
      }
    }
  }
}
