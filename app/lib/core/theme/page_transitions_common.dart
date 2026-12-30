import 'package:material_ui/material_ui.dart';

import '../layout/selection_gate.dart';
import '../routing/first_page.dart';
import 'tokens.dart';

/// Keeps a page's selectables parked until its route transition settles, via a constant
/// [SelectionGate] so `SelectionRegistrarScope` never swaps during navigation animations.
class _SelectionGate extends StatelessWidget {
  const _SelectionGate({required this.animation, required this.secondaryAnimation, required this.child});

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) => AnimatedBuilder(
      animation: secondaryAnimation,
      builder: (context, _) {
        final settled = animation.status == AnimationStatus.completed && secondaryAnimation.status == AnimationStatus.dismissed;
        return SelectionGate(enabled: settled, offstage: secondaryAnimation.status == AnimationStatus.completed, child: child!);
      },
    ),
    child: child,
  );
}

/// Shared base for page transition builders: handles first-page in-place entry, selection gating,
/// optional opaque ground painting, and reduced-motion bypass in one place.
abstract class GatedPageTransitionsBuilder extends PageTransitionsBuilder {
  const GatedPageTransitionsBuilder({this.paintGround = true});

  /// Whether to paint the scaffold background behind the page during transitions.
  final bool paintGround;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final entering = FirstPage.entersInPlace(route, animation) ? kAlwaysCompleteAnimation : animation;
    Widget page = _SelectionGate(animation: entering, secondaryAnimation: secondaryAnimation, child: child);
    if (paintGround) {
      page = ColoredBox(color: Theme.of(context).scaffoldBackgroundColor, child: page);
    }
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return page;
    return buildAnimatedTransitions<T>(route, context, entering, secondaryAnimation, page);
  }

  /// Builds the platform-specific transition animation around the already gated [child].
  @protected
  Widget buildAnimatedTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  );
}

/// "Paper slide": the new page slides in from the right like the next sheet laid on the pile, while the page
/// under it drifts a little to the left (parallax). Used on desktop and web, replacing Material's zoom /
/// fade-upwards transitions.
class AppPageTransitionsBuilder extends GatedPageTransitionsBuilder {
  const AppPageTransitionsBuilder() : super(paintGround: false);

  static final _in = Tween<Offset>(begin: const Offset(0.18, 0), end: Offset.zero);
  static final _under = Tween<Offset>(begin: Offset.zero, end: const Offset(-0.06, 0));

  @override
  Widget buildAnimatedTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: AppMotion.curve, reverseCurve: Curves.easeInCubic);
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.6, curve: Curves.easeOut),
    );
    final under = CurvedAnimation(parent: secondaryAnimation, curve: AppMotion.curve, reverseCurve: Curves.easeInCubic);
    return SafeSlideTransition(
      position: under.drive(_under),
      child: FadeTransition(
        opacity: fade,
        child: SafeSlideTransition(position: curved.drive(_in), child: child),
      ),
    );
  }
}
