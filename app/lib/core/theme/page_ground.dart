import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'page_ground_stub.dart' if (dart.library.js_interop) 'page_ground_web.dart';

/// Web: gives the browser page around the App the App's own paper colour once Flutter draws (SDD §22.79). web/index.html
/// starts with the launch screen's blue, which would otherwise stay as a border: the status and navigation bars of an
/// installed PWA, the browser's toolbar and the overscroll area. Sits under MaterialApp, so it follows the system's or
/// the pinned appearance, also when it changes at run time.
class PageGround extends StatefulWidget {
  const PageGround({super.key, required this.child, this.paint = paintPageGround});

  final Widget child;
  final void Function(String cssColor) paint;

  @override
  State<PageGround> createState() => _PageGroundState();
}

class _PageGroundState extends State<PageGround> {
  String? _painted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The appearance itself, not Theme.of(context).colorScheme: MaterialApp animates between themes, and every step of
    // that would be another write to the page.
    final color = (Theme.of(context).brightness == Brightness.dark ? AppColors.dark : AppColors.light).paper;
    final css = '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    if (css == _painted) return;
    _painted = css;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _painted == css) widget.paint(css);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
