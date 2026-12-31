import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/guards.dart';
import 'package:unicou_app/shared/account_center/account_center.dart';

void main() {
  const saved = {'verifier': 'v', 'state': 'app.1', 'from': '/teacher-invite?key=a-b_c'};
  final back = Uri.parse('https://unicou.app/login?code=x&state=app.1');

  test('the page a person was on their way to is back in the address, also after giving up', () {
    expect(withReturnTarget(back, saved)!.queryParameters, {'code': 'x', 'state': 'app.1', 'from': '/teacher-invite?key=a-b_c'});
    final refused = Uri.parse('https://unicou.app/login?error=access_denied&state=app.1');
    expect(withReturnTarget(refused, saved)!.queryParameters['from'], '/teacher-invite?key=a-b_c');
  });

  test('an answer of another trip, a trip without a target and an address that has one are left alone', () {
    expect(withReturnTarget(Uri.parse('https://unicou.app/login?code=x&state=app.2'), saved), isNull);
    expect(withReturnTarget(Uri.parse('https://unicou.app/login'), saved), isNull);
    expect(withReturnTarget(back, const {'verifier': 'v', 'state': 'app.1'}), isNull);
    expect(withReturnTarget(back.replace(queryParameters: {...back.queryParameters, 'from': '/home'}), saved), isNull);
  });

  test('once signed in, the router goes on to it, and never to another site', () {
    String? next(String from) => redirectFor(
      const SignedIn(userId: 'u', role: GlobalRole.student, displayName: 'S'),
      Uri.parse(withReturnTarget(Uri.parse('/login?code=x&state=app.1'), {...saved, 'from': from}).toString()),
    );
    expect(next('/teacher-invite?key=a-b_c'), '/teacher-invite?key=a-b_c');
    expect(next('//evil.example'), '/home');
  });
}
