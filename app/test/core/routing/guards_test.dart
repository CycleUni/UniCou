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
    // The exam's one-time sign-in code is not carried on to the page.
    expect(
      go(const AuthUnknown(), '/courses/c1/activities/a1?exam_login=el1.x.y'),
      '/?from=${Uri.encodeComponent('/courses/c1/activities/a1')}',
    );
    expect(
      go(const AuthUnknown(), '/x?tab=2&exam_login=el1.x.y'),
      '/?from=${Uri.encodeComponent('/x?tab=2')}',
    );
  });

  test('signed out: private pages go to /login?from=, public pages stay', () {
    expect(go(const SignedOut(), '/courses'), '/login?from=%2Fcourses');
    expect(go(const SignedOut(), '/home'), '/login?from=%2Fhome');
    expect(go(const SignedOut(), '/timetable'), '/login?from=%2Ftimetable');
    expect(go(const SignedOut(), '/?from=%2Fcourses%2Fc1'), '/login?from=%2Fcourses%2Fc1');
    expect(go(const SignedOut(), '/'), '/login');
    expect(go(const SignedOut(), '/login'), isNull);
  });

  test('cold start on a public page goes straight there', () {
    expect(go(const SignedOut(), '/?from=%2Flogin'), '/login');
    expect(go(const SignedOut(), '/?from=%2F%2Fevil.example'), '/login');
  });

  test('after an explicit sign-out the previous page is not remembered', () {
    expect(redirectFor(const SignedOut(), Uri.parse('/me'), forgetTarget: true), '/login');
  });

  test('signed in: auth pages and the splash bounce to `from` (same-site paths only) or /home', () {
    expect(go(student, '/login'), '/home');
    expect(go(student, '/'), '/home');
    expect(go(student, '/?from=%2Ftimetable'), '/timetable');
    expect(go(student, '/login?from=%2Fcourses%2Fc1'), '/courses/c1');
    expect(go(student, '/login?from=https%3A%2F%2Fevil.example'), '/home');
    expect(go(student, '/login?from=%2F%2Fevil.example'), '/home');
    expect(go(student, '/courses/c1/live'), isNull);
    for (final top in ['/home', '/courses', '/timetable', '/me']) {
      expect(go(student, top), isNull);
    }
  });

  test('signed in without the current terms: every page goes to /consent, then back to `from` or /home', () {
    final pending = student.copyWith(termsAccepted: false);
    expect(go(pending, '/courses/c1'), '/consent?from=%2Fcourses%2Fc1');
    expect(go(pending, '/'), '/consent');
    expect(go(pending, '/?from=%2Ftimetable'), '/consent?from=%2Ftimetable');
    expect(go(pending, '/login'), '/consent');
    expect(go(pending, '/@ken'), '/consent?from=%2F%40ken');
    expect(go(pending, '/consent'), isNull);
    expect(go(pending, '/consent?from=%2Fme'), isNull);
    expect(go(student, '/consent'), '/home');
    expect(go(student, '/consent?from=%2Fme'), '/me');
  });

  test('role gates: student-only pages', () {
    expect(go(ta, '/courses/join'), '/courses');
    expect(go(student, '/courses/join'), isNull);
    expect(go(const SignedIn(userId: 'k', role: GlobalRole.teacher, displayName: 'K'), '/courses/join'), isNull);
    expect(go(const SignedIn(userId: 'a', role: GlobalRole.admin, displayName: 'A'), '/courses/join'), '/courses');
  });

  test('profile links /@username are open signed in and out, and survive the cold start and sign-in', () {
    expect(go(const SignedOut(), '/@ken'), isNull);
    expect(go(const SignedOut(), '/@ken?pass=x'), isNull);
    expect(go(student, '/@ken'), isNull);
    expect(go(const SignedOut(), '/?from=${Uri.encodeComponent('/@ken?pass=x')}'), '/@ken?pass=x');
    expect(go(student, '/login?from=${Uri.encodeComponent('/@ken')}'), '/@ken');
    expect(go(const SignedOut(), '/%40ken'), '/@ken');
    // A bare `@` is not a profile.
    expect(go(const SignedOut(), '/@'), '/login?from=%2F%40');
  });
}
