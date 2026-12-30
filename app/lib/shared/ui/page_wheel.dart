import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

/// Lets the wheel scroll the page wherever the pointer is over it: beside the content, on the head, a toolbar or the
/// navigation. A scroll view under the pointer that can still move keeps the wheel (it asks for the event first); what is left
/// goes to the page's own scroll view, or on a page of two panes to the one nearest to the pointer.
///
/// Every [UPage] has one. It never sees the wheel over a dialog, sheet or menu: those lie above the page, not in it.
class UPageWheel extends StatefulWidget {
  const UPageWheel({super.key, required this.child});

  final Widget child;

  @override
  State<UPageWheel> createState() => _UPageWheelState();
}

/// Scrolls only with the pointer on it and is never "the page's own" scroll view ([UPageWheel]): the navigation.
class UPageWheelSkip extends StatelessWidget {
  const UPageWheelSkip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _UPageWheelState extends State<UPageWheel> {
  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    // With Shift the wheel goes sideways, which is up to what is under the pointer.
    final sideways = ScrollConfiguration.of(context).pointerAxisModifiers;
    if (HardwareKeyboard.instance.logicalKeysPressed.any(sideways.contains)) return;
    final position = _target(event.position);
    if (position == null) return;
    // A list that starts at the bottom (messages) counts the other way.
    final delta = axisDirectionIsReversed(position.axisDirection) ? -event.scrollDelta.dy : event.scrollDelta.dy;
    if ((position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent) == position.pixels) return;
    // The first to register wins, and what lies deeper is asked first: a scroll view under the pointer, then a page in this one.
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      if (!mounted) return;
      position.pointerScroll(delta);
      (e as PointerScrollEvent).respond(allowPlatformDefault: false);
    });
  }

  /// The scroll view the pointer is in, else the nearest one: beside it first, then above or below it, then the larger one.
  ScrollPosition? _target(Offset pointer) {
    ScrollPosition? best;
    (double, double, double)? bestRank;
    for (final (position, rect) in _scrollViews()) {
      final dx = _outside(pointer.dx, rect.left, rect.right);
      final dy = _outside(pointer.dy, rect.top, rect.bottom);
      final rank = (dx, dy, -rect.width * rect.height);
      if (bestRank == null || _before(rank, bestRank)) {
        best = position;
        bestRank = rank;
      }
    }
    return best;
  }

  static double _outside(double at, double from, double to) => at < from ? from - at : (at > to ? at - to : 0);

  static bool _before((double, double, double) a, (double, double, double) b) =>
      a.$1 != b.$1 ? a.$1 < b.$1 : (a.$2 != b.$2 ? a.$2 < b.$2 : a.$3 < b.$3);

  /// The outermost vertical scroll views on screen that have something to scroll.
  List<(ScrollPosition, Rect)> _scrollViews() {
    final found = <(ScrollPosition, Rect)>[];
    void visit(Element element) {
      final widget = element.widget;
      final hidden = switch (widget) {
        Offstage(:final offstage) => offstage,
        TickerMode(:final enabled) => !enabled,
        Visibility(:final visible) => !visible,
        // A field scrolls its own text.
        EditableText() || UPageWheelSkip() => true,
        _ => false,
      };
      if (hidden) return;
      if (element is StatefulElement && element.state is ScrollableState) {
        final state = element.state as ScrollableState;
        final box = element.renderObject;
        if (state.widget.axis == Axis.vertical &&
            box is RenderBox &&
            box.attached &&
            box.hasSize &&
            state.position.hasContentDimensions &&
            state.position.maxScrollExtent > state.position.minScrollExtent &&
            (state.resolvedPhysics?.shouldAcceptUserOffset(state.position) ?? true)) {
          found.add((state.position, box.localToGlobal(Offset.zero) & box.size));
          return;
        }
      }
      element.visitChildElements(visit);
    }

    context.visitChildElements(visit);
    return found;
  }

  @override
  Widget build(BuildContext context) => Listener(onPointerSignal: _onSignal, child: widget.child);
}
