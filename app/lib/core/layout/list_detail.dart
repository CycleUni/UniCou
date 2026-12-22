import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/paper/rule_divider.dart';
import 'breakpoints.dart';

/// List + detail (SDD §16.5). From `medium` up both panes show side by side; below that the detail replaces the list
/// when something is selected (callers push a route on compact, see [isSideBySide]).
///
/// On a foldable held half open, or a dual-screen device with a hinge, the split follows the fold: the list on one
/// side, the detail on the other, nothing under the hinge.
class ListDetail extends StatefulWidget {
  const ListDetail({super.key, required this.list, required this.detail, this.placeholder, this.listWidth = 360});

  final Widget list;

  /// null when nothing is selected.
  final Widget? detail;
  final Widget? placeholder;

  /// The list's preferred width. It is capped at [WindowSize.listDetailMaxListFraction] of the available
  /// width at every size class, so crossing into `expanded` at 840 never narrows the detail pane.
  final double listWidth;

  /// Whether callers show the selection beside the list (true) or push a page for it (false). Decided by the window
  /// size class (SDD §16.5), not by the space left after the navigation rail.
  static bool isSideBySide(BuildContext context) => WindowSize.of(context).showsListDetail;

  /// A fold or hinge running top to bottom that the panes should split at: any hinge, or a fold held half open
  /// (Material's guidance: a flat fold can be ignored). In window coordinates.
  static Rect? splitFeature(List<DisplayFeature> features, Size window) {
    for (final f in features) {
      final b = f.bounds;
      final vertical = b.top <= 0 && b.bottom >= window.height && b.width < window.width / 4;
      if (!vertical) continue;
      if (f.type == DisplayFeatureType.hinge) return b;
      if (f.type == DisplayFeatureType.fold && f.state == DisplayFeatureState.postureHalfOpened) return b;
    }
    return null;
  }

  @override
  State<ListDetail> createState() => _ListDetailState();
}

class _ListDetailState extends State<ListDetail> {
  /// Where this widget starts in the window, to line the split up with a fold. Only measured when there is one.
  double? _left;

  /// Neither pane is narrower than this when following a fold.
  static const _minPane = 200.0;

  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final left = box.localToGlobal(Offset.zero).dx;
    if (left != _left) setState(() => _left = left);
  }

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    if (!size.showsListDetail) return widget.detail ?? widget.list;
    // Assumes LTR (list left of the fold); on a half-open device the first frame uses the normal split until _measure runs.
    final fold = ListDetail.splitFeature(MediaQuery.displayFeaturesOf(context), MediaQuery.sizeOf(context));
    if (fold != null) SchedulerBinding.instance.addPostFrameCallback((_) => _measure());
    return LayoutBuilder(
      builder: (context, c) {
        final width = c.maxWidth;
        // The proportional cap applies at `expanded` too: a fixed 360 list at 840 would leave the detail
        // narrower than it was at 839, where the list took 40 % of the space.
        var list = (width * WindowSize.listDetailMaxListFraction).clamp(0.0, widget.listWidth);
        double? gap;
        final left = _left;
        if (fold != null && left != null) {
          final end = fold.left - left;
          if (end >= _minPane && width - (fold.right - left) >= _minPane) {
            list = end;
            gap = fold.width;
          }
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: list, child: widget.list),
            // A hinge hides its strip of the screen; a fold needs no rule, the crease is one.
            if (gap == null) const RuleDivider(vertical: true) else SizedBox(width: gap),
            Expanded(child: widget.detail ?? widget.placeholder ?? const SizedBox.shrink()),
          ],
        );
      },
    );
  }
}
