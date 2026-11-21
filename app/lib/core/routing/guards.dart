import '../auth/auth_state.dart';
import 'routes.dart';

/// Pure redirect rule (SDD §16.4) — the backend still enforces everything; this is only UX.
///  - bootstrap pending → splash;
///  - signed out on a private page → `/login?from=<page>` (no `from` after an explicit sign-out);
///  - cold start on a public page → that page (the splash must not swallow mail links);
///  - signed in on an auth page → `from` or /courses (except mail-link pages that work either way);
///  - /admin/* needs the admin role; global `ta` accounts never see student-only pages.
String? redirectFor(AuthState auth, Uri location, {bool forgetTarget = false}) {
  final path = location.path;
  final isPublic = Routes.public.contains(path);
  switch (auth) {
    case AuthUnknown():
      return path == Routes.splash ? null : '${Routes.splash}?from=${Uri.encodeComponent(location.toString())}';
    case SignedOut():
      if (isPublic) return null;
      final from = path == Routes.splash ? location.queryParameters['from'] : location.toString();
      if (from == null || from.isEmpty || from == Routes.splash || !_isLocalPath(from)) return Routes.login;
      // Cold start on a public page (e.g. `/activate` from a mail link): go straight there.
      if (Routes.public.contains(Uri.parse(from).path)) return from;
      // After an explicit sign-out the next person should not land on the previous user's page.
      return forgetTarget ? Routes.login : '${Routes.login}?from=${Uri.encodeComponent(from)}';
    case SignedIn(:final role):
      if (Routes.anyAuth.contains(path)) return null;
      if (isPublic || path == Routes.splash) {
        final from = location.queryParameters['from'];
        return from != null && _isLocalPath(from) && !Routes.public.contains(Uri.parse(from).path) ? from : Routes.courses;
      }
      if (path.startsWith('/admin') && role != GlobalRole.admin) return Routes.courses;
      if (Routes.studentOnly.contains(path) && role != GlobalRole.student) return Routes.courses;
      return null;
  }
}

/// Same-app paths only — never `//host` or `https://…` (open redirect).
bool _isLocalPath(String p) => p.startsWith('/') && !p.startsWith('//');
