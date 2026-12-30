import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/periods/period_models.dart';
import 'teacher_application.dart';

export 'teacher_application.dart';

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

/// What a new attendance sheet or schedule starts from (`attendance_defaults` of `GET /me`, SDD §11.2): the
/// teacher's last choices in any course, the server's defaults for what they never chose. Null minutes only when
/// `/me` carries no defaults at all; the dialogs then start from the policy in the app config.
class AttendanceDefaults {
  const AttendanceDefaults({this.onTimeMin, this.lateMin, this.recordLate = true, this.codeRequired = false});

  factory AttendanceDefaults.fromJson(Object? j) {
    if (j is! Map) return const AttendanceDefaults();
    return AttendanceDefaults(
      onTimeMin: (j['on_time_min'] as num?)?.toInt(),
      lateMin: (j['late_min'] as num?)?.toInt(),
      recordLate: j['record_late'] as bool? ?? true,
      codeRequired: j['code_required'] as bool? ?? false,
    );
  }

  final int? onTimeMin;
  final int? lateMin;
  final bool recordLate;
  final bool codeRequired;

  @override
  bool operator ==(Object other) =>
      other is AttendanceDefaults &&
      other.onTimeMin == onTimeMin &&
      other.lateMin == lateMin &&
      other.recordLate == recordLate &&
      other.codeRequired == codeRequired;

  @override
  int get hashCode => Object.hash(onTimeMin, lateMin, recordLate, codeRequired);
}

class SignedIn extends AuthState {
  const SignedIn({
    required this.userId,
    required this.role,
    required this.displayName,
    this.email = '',
    this.emailVerified = true,
    this.locale,
    this.defaultStudentNo,
    this.notifyPrefs = const NotifyPrefs(),
    this.periods = PeriodTable.builtin,
    this.school,
    this.schoolManaged = false,
    this.hasPassword = true,
    this.googleLinked = false,
    this.attendanceShowOnHome = true,
    this.attendanceDefaults = const AttendanceDefaults(),
    this.username,
    this.avatarUrl,
    this.timetableVisibility = TimetableVisibility.private,
    this.friendRequestsOpen = true,
    this.dismissedHints = const [],
    this.termsVersion = '',
    this.termsAccepted = true,
    this.teacherApplication = const TeacherApplicationState(),
    this.welcome = false,
    this.examSession,
  });

  /// From the `GET /me` / session response `user` object (C-AUTH-03).
  factory SignedIn.fromJson(Map<String, dynamic> j) => SignedIn(
    userId: j['id'] as String,
    role: roleFromWire(j['role'] as String? ?? 'student'),
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    emailVerified: j['email_verified'] as bool? ?? true,
    locale: j['locale'] as String?,
    defaultStudentNo: j['default_student_no'] as String?,
    notifyPrefs: j['notify_prefs'] is Map ? NotifyPrefs.fromJson(Map<String, dynamic>.from(j['notify_prefs'] as Map)) : const NotifyPrefs(),
    periods: PeriodTable.fromJson(j['periods']),
    school: j['school'] is Map ? SchoolRef.fromJson(Map<String, dynamic>.from(j['school'] as Map)) : null,
    schoolManaged: j['school_managed'] as bool? ?? false,
    hasPassword: j['has_password'] as bool? ?? true,
    googleLinked: j['google_linked'] as bool? ?? false,
    attendanceShowOnHome: j['attendance_show_on_home'] as bool? ?? true,
    attendanceDefaults: AttendanceDefaults.fromJson(j['attendance_defaults']),
    username: j['username'] as String?,
    avatarUrl: j['avatar_url'] as String?,
    timetableVisibility: TimetableVisibility.fromWire(j['timetable_visibility'] as String?),
    friendRequestsOpen: j['friend_requests_open'] as bool? ?? true,
    dismissedHints: [for (final h in (j['dismissed_hints'] as List?) ?? const []) h.toString()],
    termsVersion: j['terms'] is Map ? (j['terms'] as Map)['version'] as String? ?? '' : '',
    // A server without `terms` asks for nothing.
    termsAccepted: j['terms'] is! Map || (j['terms'] as Map)['accepted_at'] != null,
    teacherApplication: TeacherApplicationState.fromJson(j['teacher_application']),
    examSession: j['exam_session'] is Map ? ExamSession.fromJson(Map<String, dynamic>.from(j['exam_session'] as Map)) : null,
  );

  final String userId;
  final GlobalRole role;
  final String displayName;
  final String email;
  final bool emailVerified;

  /// Account language on the server (`zh-TW` / `en`; C-AUTH-05). Mails use it; the app syncs it.
  final String? locale;

  /// Pre-filled when joining a course (S-AUTH-02).
  final String? defaultStudentNo;
  final NotifyPrefs notifyPrefs;

  /// The effective period table for this user (personal → school → built-in, SDD §22.10): the rows of their
  /// timetable. It never changes a course's times.
  final PeriodTable periods;

  /// The school the user picked (or was assigned), or null.
  final SchoolRef? school;

  /// The school is not theirs to change (SDD §22.42): bound by a school account, or a school admin.
  final bool schoolManaged;

  /// Sign-in methods: an account created by Google / Apple sign-in has no password.
  final bool hasPassword;
  final bool googleLinked;

  /// Starting value of attendance "show on students' Home": the teacher's last choice, kept by the server
  /// across courses and devices (it updates whenever the switch is used).
  final bool attendanceShowOnHome;

  /// Starting values of a new sheet's minutes, record-late and code switch: the teacher's last choice (server-kept).
  final AttendanceDefaults attendanceDefaults;

  /// `@username` for the share link `<site>/@username` (SDD §22.13); null until the user picks one.
  final String? username;

  /// The CycleUni account's picture; null when it has none. Who else sees it is set in the account center.
  final String? avatarUrl;

  /// Who sees my week (SDD §22.13).
  final TimetableVisibility timetableVisibility;

  /// Whether anyone with my link may send a friend request (a friend pass works either way).
  final bool friendRequestsOpen;

  /// Tips and notices this account has closed (kept by the server, so another device or a new sign-in keeps them closed).
  final List<String> dismissedHints;

  /// The current Terms of Service / Privacy Policy version, and whether this account accepted it. Signing in is the
  /// acceptance (the login page says so): the session records it right after. A session that finds it missing (the
  /// documents changed since) stays signed in and the router shows `/consent`, where the user accepts or signs out.
  final String termsVersion;
  final bool termsAccepted;

  /// Teacher approval (SDD §22.33): a student applies and waits for the school's admins.
  final TeacherApplicationState teacherApplication;

  /// This session created the account just now (a 201 from sign-in) and it is a student who never applied: Home shows
  /// the welcome page once (SDD §22.33). App-only, never from the server.
  final bool welcome;

  /// Signed in inside Safe Exam Browser / Take a Test with a sign-in code: the session reaches that exam alone
  /// (docs/05-seb-api.md §4.2), so the app shows that exam and nothing else. Null for an ordinary session.
  final ExamSession? examSession;

  SignedIn copyWith({
    PeriodTable? periods,
    bool? attendanceShowOnHome,
    AttendanceDefaults? attendanceDefaults,
    bool? termsAccepted,
    TeacherApplicationState? teacherApplication,
    bool? welcome,
  }) => SignedIn(
    userId: userId,
    role: role,
    displayName: displayName,
    email: email,
    emailVerified: emailVerified,
    locale: locale,
    defaultStudentNo: defaultStudentNo,
    notifyPrefs: notifyPrefs,
    periods: periods ?? this.periods,
    school: school,
    schoolManaged: schoolManaged,
    hasPassword: hasPassword,
    googleLinked: googleLinked,
    attendanceShowOnHome: attendanceShowOnHome ?? this.attendanceShowOnHome,
    attendanceDefaults: attendanceDefaults ?? this.attendanceDefaults,
    username: username,
    avatarUrl: avatarUrl,
    timetableVisibility: timetableVisibility,
    friendRequestsOpen: friendRequestsOpen,
    dismissedHints: dismissedHints,
    termsVersion: termsVersion,
    termsAccepted: termsAccepted ?? this.termsAccepted,
    teacherApplication: teacherApplication ?? this.teacherApplication,
    welcome: welcome ?? this.welcome,
    examSession: examSession,
  );

  /// After `PUT|DELETE /me/periods`.
  SignedIn withPeriods(PeriodTable next) => copyWith(periods: next);

  /// Teachers and admins: the API's course-creating routes take both.
  bool get canCreateCourses => role == GlobalRole.teacher || role == GlobalRole.admin;

  /// Everyone but a global `ta` account can join courses by code (C-AUTH-03): a teacher or an admin may take someone
  /// else's course, as a student.
  bool get canJoinCourses => canJoinCoursesAs(role);

  /// The teacher application section shows for students (apply / pending / turned down), never for teachers.
  bool get showsTeacherApplication => role == GlobalRole.student;
}

/// `exam_session` of `GET /me` and a sign-in answer: what an exam-only session is for and when it ends.
class ExamSession {
  const ExamSession({required this.activityId, required this.courseId, required this.endsAt});

  factory ExamSession.fromJson(Map<String, dynamic> j) => ExamSession(
    activityId: j['activity_id'] as String,
    courseId: j['course_id'] as String,
    endsAt: DateTime.fromMillisecondsSinceEpoch((j['ends_at'] as num).toInt()),
  );

  final String activityId;
  final String courseId;
  final DateTime endsAt;
}

/// `timetable_visibility` of `GET /me`: only me (default for new accounts), me and my friends, or anyone with the link.
enum TimetableVisibility {
  private,
  friends,
  public;

  static TimetableVisibility fromWire(String? v) => values.firstWhere((e) => e.name == v, orElse: () => TimetableVisibility.private);
}

bool canJoinCoursesAs(GlobalRole role) => role != GlobalRole.ta;

/// Push notification preferences (S-AUTH-02, D-18: new announcements and question opening; attendance
/// never pushes); every kind is on by default. Keys the app does not know (such as the removed
/// `attendance_open` an older server may still send) are ignored.
class NotifyPrefs {
  const NotifyPrefs({
    this.announcement = true,
    this.activityOpen = true,
    this.examMakeup = true,
    this.teacherApplication = true,
    this.scoreChange = true,
  });

  factory NotifyPrefs.fromJson(Map<String, dynamic> j) => NotifyPrefs(
    announcement: j['announcement'] as bool? ?? true,
    activityOpen: j['activity_open'] as bool? ?? true,
    examMakeup: j['exam_makeup'] as bool? ?? true,
    teacherApplication: j['teacher_application'] as bool? ?? true,
    scoreChange: j['score_change'] as bool? ?? true,
  );

  final bool announcement;
  final bool activityOpen;

  /// T-EXAM-14: my exam make-up begins (only to the student concerned, SDD §22.32).
  final bool examMakeup;

  /// The result of my teacher application (SDD §22.33).
  final bool teacherApplication;

  /// A correction changed my exam score (SDD §22.58).
  final bool scoreChange;

  /// Wire keys, in display order.
  static const keys = ['announcement', 'activity_open', 'exam_makeup', 'score_change', 'teacher_application'];

  bool operator [](String key) => switch (key) {
    'announcement' => announcement,
    'activity_open' => activityOpen,
    'exam_makeup' => examMakeup,
    'teacher_application' => teacherApplication,
    'score_change' => scoreChange,
    _ => false,
  };

  NotifyPrefs withValue(String key, bool v) => NotifyPrefs(
    announcement: key == 'announcement' ? v : announcement,
    activityOpen: key == 'activity_open' ? v : activityOpen,
    examMakeup: key == 'exam_makeup' ? v : examMakeup,
    teacherApplication: key == 'teacher_application' ? v : teacherApplication,
    scoreChange: key == 'score_change' ? v : scoreChange,
  );
}

/// Filled by the session bootstrap; routing reacts to changes.
final authStateProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthUnknown();

  void set(AuthState next) => state = next;
}
