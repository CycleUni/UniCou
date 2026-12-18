import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/reauth_dialog.dart';
import '../analytics/analytics.dart';
import '../config/app_version.dart';
import '../config/env.dart';
import '../platform/capabilities.dart';
import 'api_base.dart';
import 'api_client.dart';
import 'cookie_hints_stub.dart' if (dart.library.js_interop) 'cookie_hints_web.dart';
import 'token_store.dart';
import 'token_stores.dart';

/// `cookie` (default) or `bearer` — the backend's WEB_AUTH_MODE, read from GET /config at start-up
/// and overridden in main(); the default keeps cookie mode until then.
final webAuthModeProvider = Provider<String>((ref) => 'cookie');

/// Picks the TokenStore for this platform and phase (SDD §16.6).
TokenStore createTokenStore({required bool isWeb, required String webAuthMode, required Uri page}) {
  if (!isWeb) return NativeTokenStore(const FlutterSecureKeyValue());
  if (webAuthMode == 'bearer') return MemoryTokenStore();
  return WebTokenStore(sameOrigin: !isCrossOrigin(Env.apiBase, page), readCookieHints: readCookieHints);
}

final tokenStoreProvider = Provider<TokenStore>(
  (ref) =>
      createTokenStore(isWeb: ref.watch(platformCapabilitiesProvider).isWeb, webAuthMode: ref.watch(webAuthModeProvider), page: Uri.base),
);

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

/// Fires when the API answers 426 `exam.errAppUpdateRequired` (SDD §22.32.5): the App shows the update notice.
final appUpdateRequiredProvider = NotifierProvider<AppUpdateRequired, AppUpdateSignal?>(AppUpdateRequired.new);

/// The minimum version the server asked for (null when it did not say), with a serial so repeats are seen.
typedef AppUpdateSignal = ({String? minVersion, int serial});

class AppUpdateRequired extends Notifier<AppUpdateSignal?> {
  @override
  AppUpdateSignal? build() => null;
  void signal(String? minVersion) => state = (minVersion: minVersion, serial: (state?.serial ?? 0) + 1);
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    appHeader: ref.watch(appHeaderProvider),
    onAppUpdateRequired: (v) => ref.read(appUpdateRequiredProvider.notifier).signal(v),
    baseUrl: apiBaseUrl(Env.apiBase, Uri.base),
    store: ref.watch(tokenStoreProvider),
    onSessionEnded: () => ref.read(sessionEndedProvider.notifier).signal(),
    onTermsRequired: () => ref.read(termsRequiredProvider.notifier).signal(),
    onReauthRequired: () => ref.read(reauthPromptProvider)(),
  );
  // Sign-in / sign-up / join / check-in / answer events for web analytics (a no-op without GA or Clarity).
  client.dio.interceptors.add(AnalyticsInterceptor(ref.read(analyticsProvider)));
  return client;
});
