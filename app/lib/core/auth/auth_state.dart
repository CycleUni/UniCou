import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  });

  /// From the `GET /me` / session response `user` object (C-AUTH-03).
  factory SignedIn.fromJson(Map<String, dynamic> j) => SignedIn(
    userId: j['id'] as String,
    role: roleFromWire(j['role'] as String? ?? 'student'),
    displayName: j['display_name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    teacherStatus: j['teacher_status'] as String? ?? 'none',
    emailVerified: j['email_verified'] as bool? ?? true,
  );

  final String userId;
  final GlobalRole role;
  final String displayName;
  final String email;

  /// `none` / `pending` / `approved` (A-07: teacher sign-ups wait for admin approval).
  final String teacherStatus;
  final bool emailVerified;

  bool get canCreateCourses => role == GlobalRole.teacher || role == GlobalRole.admin;

  /// Global `ta` accounts never use student pages such as joining a course (C-AUTH-03).
  bool get canJoinCourses => role == GlobalRole.student;
}

/// Filled by the session bootstrap; routing reacts to changes.
final authStateProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthUnknown();

  void set(AuthState next) => state = next;
}
