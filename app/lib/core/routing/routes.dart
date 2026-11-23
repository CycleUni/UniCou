/// Route paths (SDD §16.4). go_router paths are relative to `<base href>`, so `/app/courses/x` in route
/// mode is `/courses/x` here.
class Routes {
  const Routes._();

  static const splash = '/';
  static const login = '/login';
  static const register = '/register';
  static const activate = '/activate';
  static const resetPassword = '/reset-password';
  static const verifyEmail = '/verify-email';

  /// Signed-in landing (top-level shell, first destination).
  static const home = '/home';
  static const timetable = '/timetable';
  static const courses = '/courses';
  static const joinCourse = '/courses/join';
  static const archivedCourses = '/courses/archived';
  static String course(String cid) => '/courses/$cid';
  static String courseTab(String cid, String tab) => '/courses/$cid/$tab';
  static const me = '/me';
  static const adminUsers = '/admin/users';
  static const adminAudit = '/admin/audit';
  static const adminPeriods = '/admin/periods';

  /// Reachable without a session.
  static const public = {login, register, activate, resetPassword, verifyEmail};

  /// Mail-link pages that make sense signed in or out.
  static const anyAuth = {verifyEmail};

  /// Student-side pages a global `ta` account must not use (C-AUTH-03).
  static const studentOnly = {joinCourse};
}
