import 'package:go_router/go_router.dart' show StatefulNavigationShell;
import 'package:material_ui/material_ui.dart';

/// Keeps content that is mounted but not laid out out of the root SelectionArea (app.dart).
///
/// Hidden shell branches are not laid out, but their text still registers as selectable; the selection delegate then sorts selectables by screen
/// position and measures an unlaid-out ancestor (the page transition's FractionalTranslation),
/// which asserts `hasSize` in debug and breaks selection ordering in release. Disabling
/// selection for the hidden subtree keeps it from registering at all; it registers again when
/// it becomes the visible one.
///
/// The child sits under a GlobalKey so toggling [enabled] (which inserts or removes the
/// SelectionContainer.disabled wrapper) reparents it instead of remounting it: branch
/// navigators and page state survive a tab switch.
class SelectionGate extends StatefulWidget {
  const SelectionGate({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<SelectionGate> createState() => _SelectionGateState();
}

class _SelectionGateState extends State<SelectionGate> {
  final _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _childKey, child: widget.child);
    return widget.enabled ? child : SelectionContainer.disabled(child: child);
  }
}

/// The branch container for a StatefulShellRoute: go_router's IndexedStack container (only the
/// current branch laid out, the rest ticker-muted), with the hidden branches selection-gated.
Widget selectionGatedBranches(BuildContext context, StatefulNavigationShell shell, List<Widget> children) => IndexedStack(
  index: shell.currentIndex,
  children: [
    for (var i = 0; i < children.length; i++)
      TickerMode(
        enabled: i == shell.currentIndex,
        child: SelectionGate(enabled: i == shell.currentIndex, child: children[i]),
      ),
  ],
);
