import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Ctrl+S (⌘S on a Mac) saves the page or dialog around [child], wherever the focus is. [onSave] is what the save button
/// does; null while that button is disabled: the keys then do nothing, and the browser's own "save page" stays away too.
class SaveShortcut extends StatefulWidget {
  const SaveShortcut({super.key, required this.onSave, required this.child});

  final VoidCallback? onSave;
  final Widget child;

  @override
  State<SaveShortcut> createState() => _SaveShortcutState();
}

class _SaveShortcutState extends State<SaveShortcut> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Nothing covers this page: neither in its own navigator nor in one around it.
  bool get _inFront {
    BuildContext? at = context;
    while (at != null) {
      final route = ModalRoute.of(at);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      at = route.navigator?.context;
    }
    return true;
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent || e.logicalKey != LogicalKeyboardKey.keyS || !mounted) return false;
    final k = HardwareKeyboard.instance;
    final apple = defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;
    final wanted = apple ? k.isMetaPressed && !k.isControlPressed : k.isControlPressed && !k.isMetaPressed;
    if (!wanted || k.isShiftPressed || k.isAltPressed) return false;
    // Not a page under a dialog, nor a tab kept alive behind the one shown.
    if (!_inFront || !TickerMode.valuesOf(context).enabled) return false;
    // Holding the keys saves once.
    if (e is KeyDownEvent) widget.onSave?.call();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
