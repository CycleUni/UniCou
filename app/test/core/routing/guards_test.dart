import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/guards.dart';

const student = SignedIn(userId: 'u', role: GlobalRole.student, displayName: 'S');
const ta = SignedIn(userId: 't', role: GlobalRole.ta, displayName: 'T');
const admin = SignedIn(userId: 'a', role: GlobalRole.admin, displayName: 'A');

String? go(AuthState a, String loc) => redirectFor(a, Uri.parse(loc));

void main() {
  test('while the session is unknown everything waits on the splash, remembering the target', () {
    expect(go(const AuthUnknown(), '/courses/c1/live'), '/?from=${Uri.encodeComponent('/courses/c1/live')}');
    expect(go(const AuthUnknown(), '/'), isNull);
  });

  test('signed out: private pages go to /login?from=, public pages stay', () {
    expect(go(const SignedOut(), '/courses'), '/login?from=%2Fcourses');
    expect(go(const SignedOut(), '/?from=%2Fcourses%2Fc1'), '/login?from=%2Fcourses%2Fc1');
    expect(go(const SignedOut(), '/'), '/login');
    expect(go(const SignedOut(), '/login'), isNull);
    expect(go(const SignedOut(), '/activate'), isNull);
  });

  test('signed in: auth pages bounce to `from` (same-site paths only) or /courses', () {
    expect(go(student, '/login'), '/courses');
    expect(go(student, '/login?from=%2Fcourses%2Fc1'), '/courses/c1');
    expect(go(student, '/login?from=https%3A%2F%2Fevil.example'), '/courses');
    expect(go(student, '/login?from=%2F%2Fevil.example'), '/courses');
    expect(go(student, '/courses/c1/live'), isNull);
  });

  test('role gates: admin pages, student-only pages', () {
    expect(go(student, '/admin/users'), '/courses');
    expect(go(admin, '/admin/users'), isNull);
    expect(go(ta, '/courses/join'), '/courses');
    expect(go(student, '/courses/join'), isNull);
  });
}
