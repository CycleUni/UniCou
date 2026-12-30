import 'package:material_ui/material_ui.dart';

/// Buttons that a toast must not lie on: a form's submit button, a page's bottom bar, the navigation bar of a phone,
/// a sheet. The toast floats above the ones that are where it would be (see [UToast]).
class UKeepClear extends StatefulWidget {
  const UKeepClear({super.key, required this.child});

  final Widget child;

  static final _mounted = <_UKeepClearState>{};

  /// Where they are on the screen, for the ones on the page in front.
  static Set<Rect> rects() => {for (final s in _mounted) ?s._rect()};

  @override
  State<UKeepClear> createState() => _UKeepClearState();
}

class _UKeepClearState extends State<UKeepClear> {
  bool _shown = true;

  @override
  void initState() {
    super.initState();
    UKeepClear._mounted.add(this);
  }

  @override
  void dispose() {
    UKeepClear._mounted.remove(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page below another one, and a tab in the background, keep their place but are not seen.
    _shown = (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.valuesOf(context).enabled;
  }

  Rect? _rect() {
    if (!_shown) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
