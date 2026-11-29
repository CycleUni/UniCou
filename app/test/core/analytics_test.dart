import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/analytics/analytics.dart';

void main() {
  test('paths lose query, fragment and ids before they reach analytics', () {
    expect(redactPath('/activate#token=secret'), '/activate');
    expect(redactPath('/reset-password?token=abc'), '/reset-password');
    expect(redactPath('/courses/0190f0f0-0000-7000-8000-000000000001/live'), '/courses/:id/live');
    expect(redactPath('/join/AB12CD'), '/join/:code');
    expect(redactPath(''), '/');
  });

  test('successful API calls map to GA4 events', () {
    expect(eventFor('POST', '/auth/login', 200)?.name, 'login');
    expect(eventFor('POST', '/auth/google', 201)?.name, 'sign_up');
    expect(eventFor('POST', '/auth/google', 201)?.params, {'method': 'google'});
    expect(eventFor('POST', '/auth/google', 200)?.name, 'login');
    expect(eventFor('POST', '/api/v1/courses/join', 200)?.name, 'join_course');
    expect(eventFor('POST', '/attendance/x/check-in', 200)?.name, 'check_in');
    expect(eventFor('POST', '/activities/x/responses', 201)?.name, 'submit_answer');
    expect(eventFor('POST', '/assignments/x/submission', 200)?.name, 'submit_assignment');
    expect(eventFor('POST', '/auth/login', 401), isNull);
    expect(eventFor('GET', '/courses/join', 200), isNull);
  });
}
