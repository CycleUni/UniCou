import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/guards.dart';

const student = SignedIn(userId: 'u', role: GlobalRole.student, displayName: 'S');
const ta = SignedIn(userId: 't', role: GlobalRole.ta, displayName: 'T');
const admin = SignedIn(userId: 'a', role: GlobalRole.admin, displayName: 'A');

String? go(AuthState a, String loc) => redirectFor(a, Uri.parse(loc));

void main() {
  test('a link from the system comes with its host: the same page, or remembered until there is a session', () {
    const link = 'https://unicou.app/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=9';
    const local = '/courses/c1/attendance/check-in?sheet=a1&code=120034&exp=9';
    final from = Uri.encodeComponent(local);
    expect(go(const AuthUnknown(), link), '/?from=$from');
    expect(go(const SignedOut(), link), '/login?from=$from');
    expect(go(student, link), local);
    expect(go(const SignedOut(), 'https://unicou.app/@lin?pass=t'), '/@lin?pass=t');
    expect(go(student, 'https://unicou.app/questions?tab=sets#top'), '/questions?tab=sets#top');
    expect(go(student, 'https://unicou.app'), '/home');
    expect(go(student, 'https://unicou.app//evil.example/x'), '/evil.example/x');
  });

  test('while the session is unknown everything waits on the splash, remembering the target', () {
    expect(go(const AuthUnknown(), '/courses/c1/live'), '/?from=${Uri.encodeComponent('/courses/c1/live')}');
    expect(go(const AuthUnknown(), '/'), isNull);
    // The exam's one-time sign-in code is not carried on to the page.
    expect(
      go(const AuthUnknown(), '/courses/c1/activities/a1?exam_login=el1.x.y'),
      '/?from=${Uri.encodeComponent('/courses/c1/activities/a1')}',
    );
    expect(go(const AuthUnknown(), '/x?tab=2&exam_login=el1.x.y'), '/?from=${Uri.encodeComponent('/x?tab=2')}');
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

  test('after an explicit sign-out a link from the system is still remembered: it is new', () {
    expect(
      redirectFor(const SignedOut(), Uri.parse('https://unicou.app/courses/join?code=abc123'), forgetTarget: true),
      '/login?from=${Uri.encodeComponent('/courses/join?code=abc123')}',
    );
  });

  test('signed in: auth pages and the splash bounce to `from` (same-site paths only) or /home', () {
    expect(go(student, '/login'), '/home');
    expect(go(student, '/'), '/home');
    expect(go(student, '/?from=%2Ftimetable'), '/timetable');
    expect(go(student, '/login?from=%2Fcourses%2Fc1'), '/courses/c1');
    expect(go(student, '/login?from=https%3A%2F%2Fevil.example'), '/home');
    expect(go(student, '/login?from=%2F%2Fevil.example'), '/home');
    expect(go(student, '/courses/c1/live'), isNull);
    for (final top in ['/home', '/courses', '/questions', '/timetable', '/me']) {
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
    expect(go(const SignedIn(userId: 'a', role: GlobalRole.admin, displayName: 'A'), '/courses/join'), isNull);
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

  test('a share link needs an account and is kept through the cold start, sign-in and the terms', () {
    const link = '/shared-questions?key=0123456789_abcdefghijklmnopqrstuvwxyz-ABCDEF';
    final from = Uri.encodeComponent(link);
    expect(go(const AuthUnknown(), link), '/?from=$from');
    expect(go(const SignedOut(), '/?from=$from'), '/login?from=$from');
    expect(go(const SignedOut(), link), '/login?from=$from');
    expect(go(student, '/login?from=$from'), link);
    expect(go(student.copyWith(termsAccepted: false), link), '/consent?from=$from');
    expect(go(student, '/consent?from=$from'), link);
    expect(go(student, link), isNull);
  });

  group('Safe Exam Browser sign-in (docs/05-seb-api.md §4.2, §4.3)', () {
    final exam = SignedIn(
      userId: 'u',
      role: GlobalRole.student,
      displayName: 'S',
      examSession: ExamSession(activityId: 'a1', courseId: 'c1', endsAt: DateTime(2030)),
    );

    test('an exam-only session sees its exam page and nothing else', () {
      expect(go(exam, '/courses/c1/exam/a1'), '/exam-session');
      expect(go(exam, '/?from=%2Fcourses%2Fc1%2Fexam%2Fa1'), '/exam-session');
      expect(go(exam, '/home'), '/exam-session');
      expect(go(exam, '/courses/c2/live'), '/exam-session');
      expect(go(exam, '/login'), '/exam-session');
      expect(go(exam, '/exam-session'), isNull);
    });

    test('an open-book exam session also reaches its course’s announcements, and nothing past them', () {
      String? open(String loc) => redirectFor(exam, Uri.parse(loc), examOpenBook: true);
      expect(open('/courses/c1/announcements'), isNull);
      expect(open('/courses/c1/announcements/n1'), isNull);
      expect(open('/courses/c1/announcements/n1/edit'), '/exam-session');
      expect(open('/courses/c2/announcements'), '/exam-session');
      expect(open('/courses/c1/live'), '/exam-session');
      expect(go(exam, '/courses/c1/announcements'), '/exam-session');
    });

    test('an ordinary session never stays on the exam-only pages', () {
      expect(go(student, '/exam-session'), '/home');
      expect(go(student, '/exam-ended'), '/home');
      expect(go(student, '/exam-code?cid=c1&aid=a1'), '/home');
    });

    test('once it is over, the "exam over" page instead of the sign-in', () {
      expect(redirectFor(const SignedOut(), Uri.parse('/exam-session'), examEnded: true), '/exam-ended');
      expect(redirectFor(const SignedOut(), Uri.parse('/exam-ended'), examEnded: true), isNull);
      // SEB reloading the page after the session ran out.
      expect(go(const SignedOut(), '/?from=%2Fexam-session'), '/exam-ended');
    });

    test('signed out on an exam page inside the exam browser: the short code screen', () {
      String? inSeb(String loc) => redirectFor(const SignedOut(), Uri.parse(loc), examBrowser: true);
      expect(inSeb('/courses/c1/exam/a1'), '/exam-code?cid=c1&aid=a1');
      expect(inSeb('/?from=%2Fcourses%2Fc1%2Fexam%2Fa1'), '/exam-code?cid=c1&aid=a1');
      expect(inSeb('/exam-code?cid=c1&aid=a1'), isNull);
      expect(inSeb('/courses'), '/login?from=%2Fcourses');
      // In an ordinary browser the usual sign-in.
      expect(go(const SignedOut(), '/courses/c1/exam/a1'), '/login?from=%2Fcourses%2Fc1%2Fexam%2Fa1');
    });
  });
}
