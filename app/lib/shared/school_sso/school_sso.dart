import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/config/env.dart';
import '../../core/network/api_base.dart';
import '../../core/network/providers.dart';
import '../../core/network/token_store.dart';
import '../../core/platform/capabilities.dart';
import '../../features/notice/site_notice.dart' show siteStatusProvider;
import 'school_sso_native.dart' if (dart.library.js_interop) 'school_sso_web.dart' show reauthAtAccountCenter, signInAtAccountCenter;

export 'browser_trip.dart' if (dart.library.js_interop) 'school_sso_web.dart' show cancelBrowserTrip;
export 'school_sso_native.dart' if (dart.library.js_interop) 'school_sso_web.dart' show signInWithSchool;

/// Signs in on CycleUni's page in the system's browser; false when the person closed or cancelled it. Tests override it.
typedef AccountCenterSignIn = Future<bool> Function(SessionService session, {String? method});

/// The apps' sign-in with shared accounts, whatever the method; null on the web, which leaves for the same page itself.
final browserSignInProvider = Provider<AccountCenterSignIn?>(
  (ref) => ref.watch(platformCapabilitiesProvider).isWeb ? null : signInAtAccountCenter,
);

/// The same trip for "confirm your identity"; null on the web, which opens a window of its own.
final browserReauthProvider = Provider<AccountCenterSignIn?>(
  (ref) => ref.watch(platformCapabilitiesProvider).isWeb ? null : reauthAtAccountCenter,
);

/// A school whose own sign-in (OAuth 2.0 / OpenID Connect) is on: one button on the login page (SDD §22.20).
class SsoSchool {
  const SsoSchool({required this.id, required this.name, this.buttonLabel});

  factory SsoSchool.fromJson(Map<String, dynamic> j) =>
      SsoSchool(id: j['id'] as String, name: j['name'] as String, buttonLabel: j['button_label'] as String?);

  final String id;
  final String name;

  /// The school's own wording for the button (e.g. "School system account" in Chinese); null = "Sign in with `name`".
  final String? buttonLabel;
}

/// Whether this client can finish a school sign-in. The web flow ends in the API's cookies and a redirect to an
/// App path on the same origin, so it needs the cookie mode and the App and API on one origin.
bool schoolSsoSupported(ClientKind kind) =>
    !PlatformCapabilities.current().isWeb || (kind == ClientKind.web && !isCrossOrigin(Env.apiBase, Uri.base));

/// The schools with their own sign-in, from `GET /status` (asked once for the whole sign-in page). A failure just
/// means no school buttons: the other ways to sign in still work.
final ssoSchoolsProvider = FutureProvider<List<SsoSchool>>((ref) async {
  if (!schoolSsoSupported(ref.watch(tokenStoreProvider).clientKind)) return const [];
  try {
    final status = await ref.watch(siteStatusProvider.future);
    return [for (final s in status.ssoSchools) SsoSchool.fromJson(s)];
  } on Object {
    return const [];
  }
});
