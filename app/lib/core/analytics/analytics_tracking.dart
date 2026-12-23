import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import '../routing/router.dart';
import 'analytics.dart';

/// Watched by the root widget: a page view per route change (redacted path), whether the page is one where session
/// recording must stay off ([isSensitivePath]), and the signed-in role (never the user id). A no-op without web
/// analytics.
final analyticsTrackingProvider = Provider<void>((ref) {
  final analytics = ref.watch(analyticsProvider);
  if (analytics is NoAnalytics) return;
  final router = ref.watch(routerProvider);
  String? last;
  void onRoute() {
    final uri = router.routerDelegate.currentConfiguration.uri;
    analytics.setSensitive(sensitive: isSensitiveLocation(uri));
    final path = redactPath(uri.toString());
    if (path == last) return;
    last = path;
    analytics.pageView(path);
  }

  router.routerDelegate.addListener(onRoute);
  // A deep link may already be on a sensitive page before the first route notification.
  analytics.setSensitive(sensitive: isSensitiveLocation(router.routerDelegate.currentConfiguration.uri));
  ref.onDispose(() => router.routerDelegate.removeListener(onRoute));
  ref.listen(authStateProvider, (_, next) {
    if (next is SignedIn) analytics.setUser(signedIn: true, role: next.role.name);
    if (next is SignedOut) analytics.setUser(signedIn: false);
  }, fireImmediately: true);
});
