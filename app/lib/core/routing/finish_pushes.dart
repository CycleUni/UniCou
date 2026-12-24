import 'package:go_router/go_router.dart';

/// Lets `await context.push(…)` return when the browser's Back closes the page, as the App's own back button does: a list reads
/// again and a form goes on whichever way the visitor came back. go_router builds new matches from the browser's history entry
/// and forgets who waited (flutter/flutter#128122).
///
/// Only the page that shows again hears of it: after `go` to somewhere else nobody is there to go on.
void finishPushesClosedByBrowser(GoRouter router) {
  final delegate = router.routerDelegate;
  var before = <RouteMatch>[];
  void onChange() {
    final now = _pages(delegate.currentConfiguration.matches).toList();
    final old = before;
    before = now;
    for (final (i, was) in old.indexed) {
      if (was is! ImperativeRouteMatch || was.completer.isCompleted) continue;
      final still = now.where((m) => m.pageKey == was.pageKey).firstOrNull;
      if (still is ImperativeRouteMatch) {
        // Still open under what was closed, with a future of its own: the one who waits hears of that one.
        if (!identical(still.completer, was.completer)) {
          still.completer.future.then((v) {
            if (!was.completer.isCompleted) was.completer.complete(v);
          });
        }
      } else if (still == null && i > 0 && now.isNotEmpty && now.last.pageKey == old[i - 1].pageKey) {
        was.complete();
      }
    }
  }

  delegate.addListener(onChange);
}

/// Every page of the stack from the bottom up, those inside a shell included.
Iterable<RouteMatch> _pages(List<RouteMatchBase> matches) sync* {
  for (final m in matches) {
    if (m is ShellRouteMatch) yield* _pages(m.matches);
    if (m is RouteMatch) yield m;
  }
}
