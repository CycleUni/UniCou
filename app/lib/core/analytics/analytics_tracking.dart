import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import '../routing/router.dart';
import 'analytics.dart';

/// Watched by the root widget: a page view per route change (redacted path) and the signed-in role (never the
/// user id). A no-op without analytics.
final analyticsTrackingProvider = Provider<void>((ref) {
  final analytics = ref.watch(analyticsProvider);
  if (analytics is NoAnalytics) return;
  final router = ref.watch(routerProvider);
  String? last;
  void onRoute() {
    final path = redactPath(router.routerDelegate.currentConfiguration.uri.toString());
    if (path == last) return;
    last = path;
    analytics.pageView(path);
  }

  router.routerDelegate.addListener(onRoute);
  ref.onDispose(() => router.routerDelegate.removeListener(onRoute));
  ref.listen(authStateProvider, (_, next) {
    if (next is SignedIn) analytics.setUser(signedIn: true, role: next.role.name);
    if (next is SignedOut) analytics.setUser(signedIn: false);
  }, fireImmediately: true);
});
