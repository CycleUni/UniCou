import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/capabilities.dart';

/// ⌘1–⌘9 (Ctrl on Android) on the keyboard of a tablet or an open foldable go to the destinations of the navigation
/// shown (SDD §22.84). Not in a browser, where they switch tabs, and not on the desktop, which has a menu of its own.
class NavShortcuts extends StatefulWidget {
  const NavShortcuts({super.key, required this.count, required this.onSelected, required this.child});

  final int count;
  final ValueChanged<int> onSelected;
  final Widget child;

  @override
  State<NavShortcuts> createState() => _NavShortcutsState();
}

class _NavShortcutsState extends State<NavShortcuts> {
  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  final _platform = PlatformCapabilities.current();
  late final bool _on = _platform.isMobileApp;

  @override
  void initState() {
    super.initState();
    // Heard here and not by a `Shortcuts` widget: those need the focus somewhere below them, and a page just opened has none.
    if (_on) HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    if (_on) HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    if (!(_platform.isIos ? keys.isMetaPressed : keys.isControlPressed) || keys.isAltPressed || keys.isShiftPressed) return false;
    final i = _digits.indexOf(event.logicalKey);
    if (i < 0 || i >= widget.count) return false;
    // Under a dialog, another page or a hidden tab the keys are not this navigation's.
    if (!TickerMode.valuesOf(context).enabled || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    widget.onSelected(i);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
