import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/reauth_dialog.dart';
import '../analytics/analytics.dart';
import '../config/app_version.dart';
import '../config/env.dart';
import '../platform/capabilities.dart';
import 'api_base.dart';
import 'api_client.dart';
import 'cookie_hints_stub.dart' if (dart.library.js_interop) 'cookie_hints_web.dart';
import 'interceptors/session_gate.dart';
import 'token_store.dart';
import 'token_stores.dart';

/// Picks the TokenStore for this platform (SDD §16.6).
TokenStore createTokenStore({required bool isWeb, required Uri page}) {
  if (!isWeb) return NativeTokenStore(const FlutterSecureKeyValue());
  return WebTokenStore(sameOrigin: !isCrossOrigin(Env.apiBase, page), readCookieHints: readCookieHints);
}

final tokenStoreProvider = Provider<TokenStore>(
  (ref) => createTokenStore(isWeb: ref.watch(platformCapabilitiesProvider).isWeb, page: Uri.base),
);

/// Whether this browser was signed out of UniCou and nobody has signed in since: the API's `uc_signed_out` cookie, so it holds in
/// every tab and after a reload. CycleUni may still be signed in, and must not answer for the next person. Never in the apps.
final signedOutHereProvider = Provider<bool Function()>(
  (ref) =>
      () => signedOutIn(readCookieHints()),
);

bool signedOutIn(String cookies) => cookies.split(';').any((c) => c.trim().startsWith('uc_signed_out='));

/// Fires when a refresh proves the session is gone; the router listens and goes to /login.
final sessionEndedProvider = NotifierProvider<SessionEnded, int>(SessionEnded.new);

class SessionEnded extends Notifier<int> {
  @override
  int build() => 0;
  void signal() => state++;
}

/// Fires when the API answers `auth.errTermsRequired` (the terms changed mid-session); the session asks again.
final termsRequiredProvider = NotifierProvider<TermsRequired, int>(TermsRequired.new);

class TermsRequired extends Notifier<int> {
  @override
  int build() => 0;
  void signal() => state++;
}

/// Held by the session while an account restored from this device waits for the server's word (`SessionService`).
final sessionGateProvider = Provider<SessionGate>((ref) => SessionGate());

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    appHeader: ref.watch(appHeaderProvider),
    baseUrl: apiBaseUrl(Env.apiBase, Uri.base),
    store: ref.watch(tokenStoreProvider),
    gate: ref.watch(sessionGateProvider),
    onSessionEnded: () => ref.read(sessionEndedProvider.notifier).signal(),
    onTermsRequired: () => ref.read(termsRequiredProvider.notifier).signal(),
    onReauthRequired: () => ref.read(reauthPromptProvider)(),
  );
  // Sign-in / sign-up / join / check-in / answer events for analytics (a no-op without GA).
  client.dio.interceptors.add(AnalyticsInterceptor(ref.read(analyticsProvider)));
  return client;
});
