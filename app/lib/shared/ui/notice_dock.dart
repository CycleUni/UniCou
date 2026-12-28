import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/layout/selection_gate.dart' show SafeSlideTransition;
import '../../core/theme/app_colors.dart';
import 'keep_clear.dart';

/// A [notice] ([UNotice]) that comes up at the bottom of [child] and stays until it is closed: across a phone, in the right-hand
/// corner of a wider window. It is there for as long as nobody closes it, so it takes its own room instead of lying on the page's last
/// row or its buttons. Away while the keyboard is up. The tree keeps its shape with and without a notice, so [child] keeps its state.
class UNoticeDock extends StatefulWidget {
  const UNoticeDock({super.key, required this.notice, required this.child});

  /// Null: nothing to say.
  final Widget? notice;
  final Widget child;

  /// The widest card in the corner; a toast there is as wide.
  static const cornerWidth = 420.0;

  @override
  State<UNoticeDock> createState() => _UNoticeDockState();
}

class _UNoticeDockState extends State<UNoticeDock> with WidgetsBindingObserver {
  bool _keyboard = false;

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: MediaQuery.removePadding(context: context, removeBottom: notice != null, child: widget.child),
        ),
        if (notice == null) const SizedBox.shrink() else _Docked(child: notice),
      ],
    );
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
    return ColoredBox(
      color: context.appColors.paper,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, gap, side, compact ? gap : gap * 2),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? double.infinity : UNoticeDock.cornerWidth),
              child: FadeTransition(
                opacity: _in,
                child: SafeSlideTransition(
                  position: Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(_in),
                  child: UKeepClear(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
