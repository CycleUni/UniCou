import 'package:material_ui/material_ui.dart';

import '../ui/ui.dart';

/// A document page's body: the page's view, on the app's ground while it loads, with a thin bar along its top edge
/// until it has. [progress] (0–1) when the view reports it, else null: the bar sweeps.
class DocumentBody extends StatelessWidget {
  const DocumentBody({super.key, required this.loading, this.progress, required this.child});

  final bool loading;
  final double? progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Stack(
      children: [
        Positioned.fill(child: child),
        if (loading)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: UProgressBar(key: const ValueKey('document-loading'), value: progress, height: 2),
          ),
      ],
    ),
  );
}
