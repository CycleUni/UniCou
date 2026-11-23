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
  );

  bool get canCreateCourses => role == GlobalRole.teacher || role == GlobalRole.admin;

  /// Global `ta` accounts never use student pages such as joining a course (C-AUTH-03).
  bool get canJoinCourses => role == GlobalRole.student;
}

/// Push notification preferences (S-AUTH-02, D-18); every kind is on by default.
class NotifyPrefs {
  const NotifyPrefs({this.announcement = true, this.attendanceOpen = true, this.activityOpen = true});

  factory NotifyPrefs.fromJson(Map<String, dynamic> j) => NotifyPrefs(
    announcement: j['announcement'] as bool? ?? true,
    attendanceOpen: j['attendance_open'] as bool? ?? true,
    activityOpen: j['activity_open'] as bool? ?? true,
  );

  final bool announcement;
  final bool attendanceOpen;
  final bool activityOpen;

  /// Wire keys, in display order.
  static const keys = ['announcement', 'attendance_open', 'activity_open'];

  bool operator [](String key) => switch (key) {
    'announcement' => announcement,
    'attendance_open' => attendanceOpen,
    'activity_open' => activityOpen,
    _ => false,
  };

  NotifyPrefs withValue(String key, bool v) => NotifyPrefs(
    announcement: key == 'announcement' ? v : announcement,
    attendanceOpen: key == 'attendance_open' ? v : attendanceOpen,
    activityOpen: key == 'activity_open' ? v : activityOpen,
  );
}

/// Filled by the session bootstrap; routing reacts to changes.
final authStateProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthUnknown();

  void set(AuthState next) => state = next;
}
