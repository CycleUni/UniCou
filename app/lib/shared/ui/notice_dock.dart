import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/layout/selection_gate.dart' show SafeSlideTransition;
import 'keep_clear.dart';
import 'selection.dart';

/// A [notice] ([UNotice]) that floats over the bottom of [child] until it is closed: across a phone, in the right-hand corner of a
/// wider window. Nothing is painted around it and beside it the page can be used. What it covers is added to the bottom of the
/// child's `MediaQuery` padding, as for the phone's floating bar: scrolling pages add that after their last item, bottom bars stand
/// in a [SafeArea]. Away while the keyboard is up. The tree keeps its shape with and without a notice, so [child] keeps its state.
class UNoticeDock extends StatefulWidget {
  const UNoticeDock({super.key, required this.notice, required this.child});

  /// Null: nothing to say.
  final Widget? notice;
  final Widget child;

  /// The widest card in the corner, which is only as wide as its words need; a toast there too.
  static const cornerWidth = 420.0;

  /// Whether a notice should do with one line: where two panes share a small window the card lies over the ends of their rows,
  /// and a window with little height keeps it for the page.
  static bool oneLine(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    return switch (WindowSize.ofWidth(window.width)) {
      WindowSize.medium || WindowSize.expanded => true,
      _ => window.height / MediaQuery.textScalerOf(context).scale(1) < 480,
    };
  }

  @override
  State<UNoticeDock> createState() => _UNoticeDockState();
}

class _UNoticeDockState extends State<UNoticeDock> with WidgetsBindingObserver {
  bool _keyboard = false;

  /// The card with its gaps and the padding below it, as last laid out.
  double _covered = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = _keyboardUp;
  }

  /// From the view: inside a page's scaffold the media query no longer has the keyboard.
  bool get _keyboardUp => View.of(context).viewInsets.bottom > 0;

  @override
  void didChangeMetrics() {
    if (mounted && _keyboardUp != _keyboard) setState(() => _keyboard = !_keyboard);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _keyboard ? null : widget.notice;
    final media = MediaQuery.of(context);
    // Not measured in a LayoutBuilder: that builds the page only once it is laid out, so one below another page would not exist.
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaQuery(
          data: notice == null ? media : media.copyWith(padding: media.padding.copyWith(bottom: math.max(media.padding.bottom, _covered))),
          child: widget.child,
        ),
        if (notice != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _Measured(
              onHeight: (h) {
                if (mounted && h != _covered) setState(() => _covered = h);
              },
              child: _Docked(child: notice),
            ),
          ),
      ],
    );
  }
}

/// Tells the height of [child] after the frame it changed in.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;
  double? _told;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _told) return;
    _told = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}

class _Docked extends StatefulWidget {
  const _Docked({required this.child});
  final Widget child;

  @override
  State<_Docked> createState() => _DockedState();
}

class _DockedState extends State<_Docked> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
    } else if (_in.value == 0) {
      _in.forward().ignore();
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context).isCompact;
    final side = compact ? 16.0 : 24.0;
    // A window with little height keeps it for the page.
    final gap = MediaQuery.sizeOf(context).height < 480 ? 4.0 : 8.0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(side, gap, side, compact ? gap : gap * 2),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: compact
                ? const BoxConstraints(minWidth: double.infinity)
                : const BoxConstraints(maxWidth: UNoticeDock.cornerWidth),
            child: IntrinsicWidth(
              child: FadeTransition(
                opacity: _in,
                child: SafeSlideTransition(
                  position: Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(_in),
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    child: Overlay.maybeOf(context) != null
                        ? UPageSelection(child: UKeepClear(child: widget.child))
                        : UKeepClear(child: widget.child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
