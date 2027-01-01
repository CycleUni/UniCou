import 'dart:async';

import 'package:flutter/widgets.dart';

import 'routes.dart';

/// Start-up shows one thing at a time (SDD §22.85): the launch screen, then the page that was asked for, in place.
///
/// - [holdLaunchScreen] keeps the browser's launch screen up while the session is checked, so the splash route's spinner
///   does not flash between the two. An error lets it go, and so does the time it may take at most.
/// - The first page after the splash route does not slide in ([entersInPlace]); every later one does.
class FirstPage extends NavigatorObserver {
  static final _first = Expando<bool>();
  static const _longest = Duration(seconds: 5);
  static Timer? _limit;

  bool _onSplash = false;

  static void holdLaunchScreen({Duration longest = _longest}) {
    if (_limit != null) return;
    WidgetsBinding.instance.deferFirstFrame();
    _limit = Timer(longest, releaseLaunchScreen);
  }

  static void releaseLaunchScreen() {
    final limit = _limit;
    if (limit == null) return;
    limit.cancel();
    _limit = null;
    WidgetsBinding.instance.allowFirstFrame();
  }

  /// Whether [route] is the App's first page and still on its way in.
  static bool entersInPlace(Route<dynamic> route, Animation<double> animation) =>
      _first[route] == true && animation.status == AnimationStatus.forward;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Dialogs and sheets have no page.
    if (route.settings is! Page) return;
    if (route.settings.name == Routes.splash) {
      _onSplash = true;
    } else if (_onSplash) {
      _onSplash = false;
      _first[route] = true;
      // After the frame that built the page: the first one drawn already shows it.
      WidgetsBinding.instance.addPostFrameCallback((_) => releaseLaunchScreen());
    }
  }
}
