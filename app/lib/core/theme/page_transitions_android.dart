import 'package:material_ui/material_ui.dart';

import 'page_transitions_common.dart';

/// Android transition that opts into the system predictive back gesture (API 34+).
class AndroidPageTransitionsBuilder extends GatedPageTransitionsBuilder {
  const AndroidPageTransitionsBuilder();

  // Keep the default 300ms transitionDuration so non-gesture navigation timing stays unchanged
  // while predictive back's commit interval finishes crisply.
  @override
  Widget buildAnimatedTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => PredictiveBackPageTransitionsBuilder(
    // The page itself moves, not a picture of it: a picture freezes the scanner's camera and fails on a page taller than a texture.
    allowSnapshotting: false,
    fallbackColor: Theme.of(context).scaffoldBackgroundColor,
  ).buildTransitions(route, context, animation, secondaryAnimation, child);
}
