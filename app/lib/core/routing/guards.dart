import '../auth/auth_state.dart';
import 'exam_lock.dart';
import 'routes.dart';

/// Pure redirect rule (SDD §16.4) — the backend still enforces everything; this is only UX.
///  - a link the system opened the App with comes with its host → the rules below for the same address without it, which is
///    remembered even right after an explicit sign-out;
///  - bootstrap pending → splash;
///  - signed out on a private page → `/login?from=<page>` (no `from` after an explicit sign-out);
///  - cold start on a public page → that page;
///  - signed in on an auth page or the splash → `from` or /home;
///  - signed in without the current terms accepted → `/consent?from=<page>`, wherever it was going; back to `from`
///    (or /home) once accepted;
///  - `/@username` profile links are open to both: no redirect either way, and a cold start lands there;
///  - global `ta` / admin accounts never see student-only pages (students and teachers do) (back to /courses, where the join page lives);
///  - an exam-only session (signed in inside Safe Exam Browser / Take a Test) only ever sees its exam
///    ([Routes.examSession]) and, for an open-book exam ([examOpenBook]), its course's announcements (examLockRedirect);
///    once it is over ([examEnded]), or reopened after it ran out, the "exam over" page;
///  - signed out inside an exam browser ([examBrowser]) on an exam's page → the short code screen.
String? redirectFor(
  AuthState auth,
  Uri location, {
  bool forgetTarget = false,
  bool examEnded = false,
  bool examBrowser = false,
  bool examOpenBook = false,
}) {
  // A link from the system (iOS, Android): only the page changes, so the host is not checked. Leading slashes
  // are collapsed, or `//host` would read as another site.
  if (location.hasScheme || location.hasAuthority) {
    final local = Uri(
      path: '/${location.path.replaceFirst(RegExp('^/+'), '')}',
      query: location.hasQuery ? location.query : null,
      fragment: location.hasFragment ? location.fragment : null,
    );
    // Without [forgetTarget]: that is about the page the previous user left, and this link has just arrived.
    return redirectFor(auth, local, examEnded: examEnded, examBrowser: examBrowser, examOpenBook: examOpenBook) ?? local.toString();
  }
  final path = location.path;
  // A link whose `@` came percent-encoded: the same profile.
  if (path.startsWith('/%40')) return location.replace(path: '/@${path.substring(4)}').toString();
  final isPublic = Routes.public.contains(path);
  final isOpen = Routes.isOpen(path);
  switch (auth) {
    case AuthUnknown():
      return path == Routes.splash ? null : '${Routes.splash}?from=${Uri.encodeComponent(_withoutExamLogin(location).toString())}';
    case SignedOut():
      if (examEnded) return path == Routes.examEnded ? null : Routes.examEnded;
      if (isPublic || isOpen || path == Routes.examCode || path == Routes.examEnded) return null;
      final from = path == Routes.splash ? location.queryParameters['from'] : location.toString();
      if (from == null || from.isEmpty || from == Routes.splash || !_isLocalPath(from)) return Routes.login;
      // Cold start on a public page: go straight there.
      final fromPath = Uri.parse(from).path;
      // The exam-only session's page after it ran out (SEB reloading it): nothing to sign in to any more.
      if (fromPath == Routes.examSession) return Routes.examEnded;
      final exam = examBrowser ? Routes.examOf(fromPath) : null;
      if (exam != null) return Routes.examCodeFor(exam.cid, exam.aid);
      if (Routes.public.contains(fromPath) || Routes.isOpen(fromPath)) return from;
      // After an explicit sign-out the next person should not land on the previous user's page.
      return forgetTarget ? Routes.login : '${Routes.login}?from=${Uri.encodeComponent(from)}';
    case SignedIn(:final role, :final termsAccepted, :final examSession):
      if (!termsAccepted) {
        if (path == Routes.consent) return null;
        final from = path == Routes.splash || isPublic ? location.queryParameters['from'] : location.toString();
        return from == null ||
                from.isEmpty ||
                !_isLocalPath(from) ||
                Routes.public.contains(Uri.parse(from).path) ||
                Uri.parse(from).path == Routes.consent ||
                from == Routes.splash
            ? Routes.consent
            : '${Routes.consent}?from=${Uri.encodeComponent(from)}';
      }
      if (examSession != null) {
        return examLockRedirect(path, home: Routes.examSession, courseId: examSession.courseId, openBook: examOpenBook);
      }
      if (path == Routes.examSession || path == Routes.examEnded || path == Routes.examCode) return Routes.home;
      if (isOpen) return null;
      if (isPublic || path == Routes.splash || path == Routes.consent) {
        final from = location.queryParameters['from'];
        return from != null && _isLocalPath(from) && !Routes.public.contains(Uri.parse(from).path) ? from : Routes.home;
      }
      if (Routes.studentOnly.contains(path) && !canJoinCoursesAs(role)) return Routes.courses;
      return null;
  }
}

/// Same-app paths only — never `//host` or `https://…` (open redirect).
bool _isLocalPath(String p) => p.startsWith('/') && !p.startsWith('//');

/// The exam's one-time sign-in code is used at start-up and never kept in the address (history, a shared link).
Uri _withoutExamLogin(Uri u) {
  if (!u.queryParameters.containsKey('exam_login')) return u;
  final q = Map<String, String>.from(u.queryParameters)..remove('exam_login');
  return q.isEmpty ? Uri(path: u.path, fragment: u.hasFragment ? u.fragment : null) : u.replace(queryParameters: q);
}
