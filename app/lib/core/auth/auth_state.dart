import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/periods/period_models.dart';

/// Global roles (SDD §6.6).
enum GlobalRole { student, ta, teacher, admin }

GlobalRole roleFromWire(String r) => GlobalRole.values.firstWhere((v) => v.name == r, orElse: () => GlobalRole.student);

/// Who is signed in. `unknown` while the session bootstrap (M1-F02) runs.
sealed class AuthState {
  const AuthState();
}

class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class SignedOut extends AuthState {
  const SignedOut();
}

/// The school an account belongs to (`school` of `GET /me`; docs/04-admin.md §4.3).
class SchoolRef {
  const SchoolRef({required this.id, required this.name});

  factory SchoolRef.fromJson(Map<String, dynamic> j) => SchoolRef(id: j['id'] as String, name: j['name'] as String? ?? '');

  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is SchoolRef && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

class SignedIn extends AuthState {
  const SignedIn({
    required this.userId,
    required this.role,
    required this.displayName,
    this.email = '',
    this.teacherStatus = 'none',
    this.emailVerified = true,
    this.locale,
    this.defaultStudentNo,
    this.notifyPrefs = const NotifyPrefs(),
    this.periods = PeriodTable.builtin,
    this.adminScope = 'platform',
    this.school,
  });

  /// From the `GET /me` / session response `user` object (C-AUTH-03).
  factory SignedIn.fromJson(Map<String, dynamic> j) => SignedIn(
    userId: j['id'] as String,
    role: roleFromWire(j['role'] as String? ?? 'student'),
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    teacherStatus: j['teacher_status'] as String? ?? 'none',
    emailVerified: j['email_verified'] as bool? ?? true,
    locale: j['locale'] as String?,
    defaultStudentNo: j['default_student_no'] as String?,
    notifyPrefs: j['notify_prefs'] is Map ? NotifyPrefs.fromJson(Map<String, dynamic>.from(j['notify_prefs'] as Map)) : const NotifyPrefs(),
    periods: PeriodTable.fromJson(j['periods']),
    adminScope: j['admin_scope'] as String? ?? 'platform',
    school: j['school'] is Map ? SchoolRef.fromJson(Map<String, dynamic>.from(j['school'] as Map)) : null,
  );

  final String userId;
  final GlobalRole role;
  final String displayName;
  final String email;

  /// `none` / `pending` / `approved` (A-07: teacher sign-ups wait for admin approval).
  final String teacherStatus;
  final bool emailVerified;

  /// Account language on the server (`zh-TW` / `en`; C-AUTH-05). Mails use it; the app syncs it.
  final String? locale;

  /// Pre-filled when joining a course (S-AUTH-02).
  final String? defaultStudentNo;
  final NotifyPrefs notifyPrefs;

  /// The effective period table for this user (personal → school → built-in, SDD §22.10): the rows of their
  /// timetable. It never changes a course's times.
  final PeriodTable periods;

  /// `platform` (site owner) or `school` (school staff); only meaningful for [GlobalRole.admin] (docs/04-admin.md §4.1).
  final String adminScope;

  /// The school the user picked (or was assigned), or null.
  final SchoolRef? school;

  /// School staff cannot use the platform-level admin pages (audit, platform default periods).
  bool get isPlatformAdmin => role == GlobalRole.admin && adminScope == 'platform';

  /// After `PUT|DELETE /me/periods`.
  SignedIn withPeriods(PeriodTable next) => SignedIn(
    userId: userId,
    role: role,
    displayName: displayName,
    email: email,
    teacherStatus: teacherStatus,
    emailVerified: emailVerified,
    locale: locale,
    defaultStudentNo: defaultStudentNo,
    notifyPrefs: notifyPrefs,
    periods: next,
    adminScope: adminScope,
    school: school,
  );

  bool get canCreateCourses => role == GlobalRole.teacher || role == GlobalRole.admin;

  /// Global `ta` accounts never use student pages such as joining a course (C-AUTH-03).
  bool get canJoinCourses => role == GlobalRole.student;
}

/// Push notification preferences (S-AUTH-02, D-18: new announcements and question opening; attendance
/// never pushes); every kind is on by default. Keys the app does not know (such as the removed
/// `attendance_open` an older server may still send) are ignored.
class NotifyPrefs {
  const NotifyPrefs({this.announcement = true, this.activityOpen = true});

  factory NotifyPrefs.fromJson(Map<String, dynamic> j) =>
      NotifyPrefs(announcement: j['announcement'] as bool? ?? true, activityOpen: j['activity_open'] as bool? ?? true);

  final bool announcement;
  final bool activityOpen;

  /// Wire keys, in display order.
  static const keys = ['announcement', 'activity_open'];

  bool operator [](String key) => switch (key) {
    'announcement' => announcement,
    'activity_open' => activityOpen,
    _ => false,
  };

  NotifyPrefs withValue(String key, bool v) =>
      NotifyPrefs(announcement: key == 'announcement' ? v : announcement, activityOpen: key == 'activity_open' ? v : activityOpen);
}

/// Filled by the session bootstrap; routing reacts to changes.
final authStateProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthUnknown();

  void set(AuthState next) => state = next;
}
