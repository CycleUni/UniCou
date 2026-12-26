import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web/web.dart' as web;

import '../../core/auth/session.dart';
import '../../core/config/env.dart';
import '../../core/network/api_base.dart';

/// Web: a full-page trip through the school's sign-in. The API's callback sets the session cookies and sends the
/// browser back to [returnTo] (an App path), or to `/login?sso_error=<code>` — the login page shows that error.
Future<void> signInWithSchool(WidgetRef ref, String schoolId, {String? returnTo}) async {
  if (Env.demo) return; // the demo leaves its own folder for nothing
  await ref.read(sessionProvider).beforeSignInElsewhere();
  final start = Uri.parse('${apiBaseUrl(Env.apiBase, Uri.base)}/auth/sso/${Uri.encodeComponent(schoolId)}/start');
  web.window.location.assign(start.replace(queryParameters: {'return_to': returnTo ?? '/'}).toString());
}

/// The apps only: the web opens CycleUni's page itself (account_center_web.dart).
Future<bool> signInAtAccountCenter(SessionService session, {String? method}) async => false;
Future<bool> reauthAtAccountCenter(SessionService session, {String? method}) async => false;

/// The web leaves the page: there is no trip to give up.
void cancelBrowserTrip() {}
