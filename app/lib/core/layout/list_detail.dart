import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/paper/rule_divider.dart';
import '../../shared/ui/page.dart';
import 'breakpoints.dart';
import 'fold_split.dart';
import 'selection_gate.dart';

/// List + detail (SDD §16.5). In a window with room for both ([isSideBySide]) the panes show side by side; below that the
/// detail replaces the list when something is selected (callers push a route there).
///
/// On a foldable held half open, or a dual-screen device with a hinge, the split follows the fold: the list on one
/// side, the detail on the other, nothing under the hinge.
///
/// Both panes keep their state (scroll position, a half-typed form) when the window changes size: folding, unfolding,
/// rotating or resizing only moves them. So pass [detail] whenever something is selected, also on compact, together with
/// [onCloseDetail]: a device folded with a detail open goes on showing it, with a way back to the list.
class ListDetail extends StatelessWidget {
  const ListDetail({
    super.key,
    required this.list,
    required this.detail,
    this.placeholder,
    this.listWidth = 360,
    this.onCloseDetail,
    this.detailHoldsBack,
    this.compactShowsDetail = true,
    this.nothingToPick = false,
  });

  final Widget list;

  /// null when nothing is selected.
  final Widget? detail;
  final Widget? placeholder;

  /// The list's preferred width; it grows with a very wide window. It is capped at [WindowSize.listDetailMaxListFraction] of the available
  /// width at every size class, so crossing into `expanded` at 840 never narrows the detail pane, but it gets [WindowSize.listDetailMinList] first.
  final double listWidth;

  /// Back to the list on a compact window, from a detail that was opened beside it: the head's back button and the
  /// system's back. Null: the page has its own way back.
  final VoidCallback? onCloseDetail;

  /// Whether the detail asks for itself before the system's back leaves it (an editor with unsaved edits); once it lets
  /// go it pops again, and then [onCloseDetail] runs.
  final bool Function()? detailHoldsBack;

  /// False: compact shows the list and keeps [detail] out of sight (a default the person did not open).
  final bool compactShowsDetail;

  /// The list is empty for good (not only filtered): with no detail open its empty view has the whole page, and no second
  /// illustration beside it asks to pick what is not there.
  final bool nothingToPick;

  /// Whether callers show the selection beside the list (true) or push a page for it (false). Decided by the window
  /// (SDD §16.5), not by the space left after the navigation rail, so that a page can ask before it is laid out. A hinge or a
  /// half-open fold parts any window from `medium` up.
  static bool isSideBySide(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    return window.width >= WindowSize.listDetailMinWidth ||
        (!WindowSize.ofWidth(window.width).isCompact && FoldSplit.vertical(MediaQuery.displayFeaturesOf(context), window) != null);
  }

  double _listWidth(double width) => math.min(
    math.max(width * WindowSize.listDetailMaxListFraction, WindowSize.listDetailMinList),
    // A very wide window gives the list some of its room too: a third more at most.
    math.min((width * WindowSize.listDetailWideFraction).clamp(listWidth, listWidth * 4 / 3), width / 2),
  );

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    final two = isSideBySide(context) && !(nothingToPick && detail == null);
    final showsDetail = two || (detail != null && compactShowsDetail);
    final showsList = two || !showsDetail;
    final back = two || !showsDetail ? null : onCloseDetail;
    // The same widgets at every size, only placed differently: a subtree that moved elsewhere would start over.
    return PopScope(
      canPop: back == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !(detailHoldsBack?.call() ?? false)) back?.call();
      },
      child: FoldSplit(
        enabled: two,
        builder: (context, width, cut) {
          // The proportional cap applies at `expanded` too: a fixed 360 list at 840 would leave the detail
          // narrower than it was at 839, where the list took 40 % of the space.
          final list = cut?.first ?? (two ? _listWidth(width) : width);
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                key: const ValueKey('list-pane'),
                left: 0,
                top: 0,
                bottom: 0,
                width: list,
                child: _Pane(shown: showsList, child: this.list),
              ),
              if (two || detail != null)
                Positioned(
                  key: const ValueKey('detail-pane'),
                  left: two ? list : 0,
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: _Pane(
                    shown: showsDetail,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (back != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: UBackButton(key: const ValueKey('detail-back'), onPressed: back),
                          ),
                        Expanded(
                          key: const ValueKey('detail-body'),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // A hinge hides its strip of the screen; a fold needs no rule, the crease is one.
                              if (two) cut == null ? const RuleDivider(vertical: true) : SizedBox(width: cut.gap),
                              Expanded(key: const ValueKey('detail-content'), child: detail ?? placeholder ?? const SizedBox.shrink()),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A pane that keeps its state while it is out of sight: not painted, not focusable, no animations.
class _Pane extends StatelessWidget {
  const _Pane({required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !shown,
    child: ExcludeFocus(
      excluding: !shown,
      child: SelectionGate(
        enabled: shown,
        offstage: !shown,
        child: TickerMode(enabled: shown, child: child),
      ),
    ),
  );
}
