import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Where a fold or hinge cuts a two-pane layout: the first pane's width (its height, one above the other) and the strip
/// nothing goes into (0 for a fold, which is only a crease).
typedef FoldCut = ({double first, double gap});

/// Builds a two-pane layout that knows where the screen folds. [builder] gets the width it has (its height, for
/// [Axis.vertical]: a device standing half open on a table) and the [FoldCut], or null when there is nothing to follow (most devices, a flat fold, one that would leave a pane too narrow).
class FoldSplit extends StatefulWidget {
  const FoldSplit({super.key, this.axis = Axis.horizontal, required this.builder, this.enabled = true});

  /// How the panes lie: beside each other, or one above the other.
  final Axis axis;

  final Widget Function(BuildContext context, double extent, FoldCut? cut) builder;

  /// False while the panes are not side by side.
  final bool enabled;

  /// A fold or hinge running top to bottom that the panes should split at: any hinge, or a fold held half open
  /// (Material's guidance: a flat fold can be ignored). In window coordinates.
  static Rect? vertical(List<DisplayFeature> features, Size window) {
    for (final f in features) {
      final b = f.bounds;
      if (b.top <= 0 && b.bottom >= window.height && b.width < window.width / 4 && _separates(f)) return b;
    }
    return null;
  }

  /// The same, running from side to side: a half-open device standing on a table (tabletop posture).
  static Rect? horizontal(List<DisplayFeature> features, Size window) {
    for (final f in features) {
      final b = f.bounds;
      if (b.left <= 0 && b.right >= window.width && b.height < window.height / 4 && _separates(f)) return b;
    }
    return null;
  }

  static bool _separates(DisplayFeature f) =>
      f.type == DisplayFeatureType.hinge || (f.type == DisplayFeatureType.fold && f.state == DisplayFeatureState.postureHalfOpened);

  @override
  State<FoldSplit> createState() => _FoldSplitState();
}

class _FoldSplitState extends State<FoldSplit> {
  /// Where this widget starts in the window, to line the split up with a fold. Only measured when there is one.
  double? _start;

  /// Neither pane is smaller than this when following a fold.
  static const _minPane = 200.0;

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final at = box.localToGlobal(Offset.zero);
    final start = widget.axis == Axis.horizontal ? at.dx : at.dy;
    if (start != _start) setState(() => _start = start);
  }

  @override
  Widget build(BuildContext context) {
    // Assumes LTR; on a half-open device the first frame uses the normal split until _measure runs.
    final beside = widget.axis == Axis.horizontal;
    final fold = widget.enabled
        ? (beside ? FoldSplit.vertical : FoldSplit.horizontal)(MediaQuery.displayFeaturesOf(context), MediaQuery.sizeOf(context))
        : null;
    if (fold != null) SchedulerBinding.instance.addPostFrameCallback((_) => _measure());
    return LayoutBuilder(
      builder: (context, c) {
        final extent = beside ? c.maxWidth : c.maxHeight;
        final start = _start;
        FoldCut? cut;
        if (fold != null && start != null) {
          final (from, to) = beside ? (fold.left, fold.right) : (fold.top, fold.bottom);
          if (from - start >= _minPane && extent - (to - start) >= _minPane) cut = (first: from - start, gap: to - from);
        }
        return widget.builder(context, extent, cut);
      },
    );
  }
}

/// One reading column (a check-in, an exam paper) on a device held half open like a book: [child] keeps to the first side,
/// so no line, button or countdown lies across the fold. Everywhere else it has the whole width.
class OneSideOfFold extends StatelessWidget {
  const OneSideOfFold({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FoldSplit(
    builder: (context, width, cut) => Align(
      alignment: AlignmentDirectional.topStart,
      child: SizedBox(width: cut?.first ?? width, child: child),
    ),
  );
}
