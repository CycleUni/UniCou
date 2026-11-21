import '../auth/auth_state.dart';
import 'routes.dart';

/// Pure redirect rule (SDD §16.4) — the backend still enforces everything; this is only UX.
///  - bootstrap pending → splash;
///  - signed out on a private page → `/login?from=<page>`;
///  - signed in on an auth page → `from` or /courses;
///  - /admin/* needs the admin role; global `ta` accounts never see student-only pages.
String? redirectFor(AuthState auth, Uri location) {
  final path = location.path;
  final isPublic = Routes.public.contains(path);
  switch (auth) {
    case AuthUnknown():
      return path == Routes.splash ? null : '${Routes.splash}?from=${Uri.encodeComponent(location.toString())}';
    case SignedOut():
      if (isPublic) return null;
      final from = path == Routes.splash ? location.queryParameters['from'] : location.toString();
      return from == null || from.isEmpty || from == Routes.splash ? Routes.login : '${Routes.login}?from=${Uri.encodeComponent(from)}';
    case SignedIn(:final role):
      if (isPublic || path == Routes.splash) {
        final from = location.queryParameters['from'];
        return from != null && from.startsWith('/') && !from.startsWith('//') ? from : Routes.courses;
      }
      if (path.startsWith('/admin') && role != GlobalRole.admin) return Routes.courses;
      if (Routes.studentOnly.contains(path) && role != GlobalRole.student) return Routes.courses;
      return null;
  }
}
