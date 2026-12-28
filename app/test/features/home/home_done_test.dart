import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/home/home_repository.dart';
import 'package:unicou_app/features/live/student_answer.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../exam/exam_fixtures.dart';
import 'home_fixtures.dart';

Future<void> _connectCourseLive(
  WidgetTester tester,
  FakeApi api, {
  List<Object> attendance = const [],
  List<Object> activities = const [],
}) async {
  await tester.pump();
  final conn = api.live.connections.lastWhere((c) => c.uri.path.contains('/courses/c1/'));
  conn.open();
  await tester.pump();
  conn.push(
    'snapshot',
    seq: 1,
    ts: DateTime.now().millisecondsSinceEpoch,
    data: {'server_now': 0, 'attendance': attendance, 'activities': activities},
  );
  await pumpFrames(tester);
}

Map<String, Object?> _checkInReceipt() => {
  'status': 'on_time',
  'checked_in_at': DateTime(2026, 11, 23, 10, 0, 5).millisecondsSinceEpoch,
  'gps_flag': 'none',
};

Map<String, Object?> _answerReceipt() => {
  'response_id': 'r1',
  'rev': 1,
  'accepted_at': DateTime(2026, 11, 23, 10, 0, 5).millisecondsSinceEpoch,
  'ends_at': null,
  'revise_allowed': false,
};

Map<String, Object?> _examReceipt() => {
  'submission_id': 'sub1',
  'rev': 1,
  'accepted_at': DateTime(2026, 11, 23, 10, 5).millisecondsSinceEpoch,
  'revise_allowed': false,
  'group_id': null,
  'answers': [
    {'item_id': 'i1', 'response_id': 'r1', 'rev': 1},
  ],
};

void main() {
  testWidgets('student check-in marks the Home attendance row done locally with no extra GET /me/home', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(role: 'student'),
      'GET /me/home': (o) async => json(
        homeJson(
          live: [live('at1', kind: 'attendance', title: '第 5 週點名')],
        ),
      ),
      'POST /attendance/at1/check-in': (o) async => json(_checkInReceipt()),
    }, me: meJson(id: 's1', role: 'student'));

    final c = await bootApp(tester, api, location: '/home');
    expect(find.byKey(const ValueKey('home-live-action-at1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-done-at1')), findsNothing);
    final homeReads = api.calls('GET', '/me/home').length;

    await tester.tap(find.byKey(const ValueKey('home-live-action-at1')));
    await pumpFrames(tester);
    await _connectCourseLive(tester, api, attendance: [liveSheet(id: 'at1')]);
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/at1/check-in'), hasLength(1));

    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-done-at1')), findsOneWidget);
    expect(find.text('已簽到'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-action-at1')), findsNothing);
    expect(api.calls('GET', '/me/home'), hasLength(homeReads));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('answering a live question marks the Home row done locally with no extra GET /me/home', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /me/home': (o) async => json(homeJson(live: [live('q1', title: '隨堂題')])),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async => json(_answerReceipt()),
    }, me: meJson(id: 's1', role: 'student'));

    final c = await bootApp(tester, api, location: '/home');
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsOneWidget);
    final homeReads = api.calls('GET', '/me/home').length;

    await tester.tap(find.byKey(const ValueKey('home-live-action-q1')));
    await pumpFrames(tester);
    await _connectCourseLive(tester, api, activities: [liveActivity(id: 'q1')]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();

    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-done-q1')), findsOneWidget);
    expect(find.text('已作答'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsNothing);
    expect(api.calls('GET', '/me/home'), hasLength(homeReads));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('handing in an exam marks the Home row done locally with no extra GET /me/home', (tester) async {
    final items = [examItem('i1', withKey: false)];
    final endsAt = DateTime.now().millisecondsSinceEpoch + 600000;
    final api = await signedInApi({
      ...activityRoutes(role: 'student'),
      'GET /me/home': (o) async => json(
        homeJson(
          live: [live('q1', activityKind: 'exam', title: '期中考')],
        ),
      ),
      'GET /activities/q1/exam-entry': (o) async => json({
        'state': 'started',
        'run_no': 1,
        'title': '期中考',
        'course_title': '微積分',
        'display_name': '學生',
        'email': 's1@example.edu',
        'question_count': 1,
      }),
      'GET /activities/q1': (o) async => json(examJson(student: true, items: items, endsAt: endsAt, mySubmission: submissionJson())),
      'GET /activities/q1/my-response': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'run_no': 1,
        'answer_mode': 'individual',
        'submission': submissionJson(),
        'results': <Object>[],
      }),
      'GET /activities/q1/draft': (o) async => json({'draft': null}),
      'POST /activities/q1/submission': (o) async => json(_examReceipt()),
    }, me: meJson(id: 's1', role: 'student'));

    final c = await bootApp(tester, api, location: '/home', size: const Size(600, 1200));
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsOneWidget);
    final homeReads = api.calls('GET', '/me/home').length;

    await tester.tap(find.byKey(const ValueKey('home-live-action-q1')));
    await pumpFrames(tester);
    await _connectCourseLive(
      tester,
      api,
      activities: [liveActivity(id: 'q1', kind: 'exam', endsAt: endsAt, items: items)],
    );
    await tester.tap(find.byKey(const ValueKey('exam-option-0')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('exam-submit')));
    await tester.tap(find.byKey(const ValueKey('exam-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('exam-hand-in')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(1));

    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-done-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsNothing);
    expect(api.calls('GET', '/me/home'), hasLength(homeReads));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('failed check-in and offline queued answer do not mark Home done until accepted by the server', (tester) async {
    var answerUp = false;
    final api = await signedInApi({
      ...attendanceRoutes(role: 'student'),
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /me/home': (o) async => json(
        homeJson(
          live: [
            live('at1', kind: 'attendance', title: '有碼點名'),
            live('q1', title: '離線題'),
          ],
        ),
      ),
      'POST /attendance/at1/check-in': (o) async => FakeResponse.error(400, 'attendance.errCodeInvalid'),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async => answerUp ? json(_answerReceipt()) : FakeResponse.error(503, 'common.errUnavailable'),
    }, me: meJson(id: 's1', role: 'student'));

    final c = await bootApp(tester, api, location: '/home');
    final homeReads = api.calls('GET', '/me/home').length;

    // Rejected check-in: Home stays not done.
    await tester.tap(find.byKey(const ValueKey('home-live-action-at1')));
    await pumpFrames(tester);
    await _connectCourseLive(
      tester,
      api,
      attendance: [liveSheet(id: 'at1', code: true)],
      activities: [liveActivity(id: 'q1')],
    );
    await tester.enterText(find.byKey(const ValueKey('attend-code')), '123456');
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/at1/check-in'), hasLength(1));

    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-action-at1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-done-at1')), findsNothing);

    // Offline queued answer: Home stays not done while waiting in the outbox.
    api.connectivity.add([ConnectivityResult.none]);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('home-live-action-q1')));
    await tester.tap(find.byKey(const ValueKey('home-live-action-q1')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    for (final d in answerRetryDelays) {
      await tester.pump(d);
    }
    await tester.pumpAndSettle();

    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-done-q1')), findsNothing);

    // Connection returns and the outbox delivers: Home flips to done without re-reading /me/home.
    answerUp = true;
    api.connectivity.add([ConnectivityResult.wifi]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-done-q1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-action-q1')), findsNothing);
    expect(api.calls('GET', '/me/home'), hasLength(homeReads));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a Home read started before the action that lands after it keeps done:true', (tester) async {
    Completer<FakeResponse>? slowHome;
    var homeCalls = 0;
    final api = await signedInApi({
      ...attendanceRoutes(role: 'student'),
      'GET /me/home': (o) async {
        homeCalls++;
        if (homeCalls == 1) {
          return json(
            homeJson(
              live: [live('at1', kind: 'attendance', title: '點名')],
            ),
          );
        }
        return (slowHome = Completer<FakeResponse>()).future;
      },
      'POST /attendance/at1/check-in': (o) async => json(_checkInReceipt()),
    }, me: meJson(id: 's1', role: 'student'));

    final c = await bootApp(tester, api, location: '/home');
    expect(find.byKey(const ValueKey('home-live-action-at1')), findsOneWidget);

    // Start a Home read BEFORE the student checks in.
    c.invalidate(homeProvider);
    await pumpFrames(tester);
    expect(slowHome, isNotNull);

    // Student checks in while that Home read is still in flight.
    await tester.tap(find.byKey(const ValueKey('home-live-action-at1')));
    await pumpFrames(tester);
    await _connectCourseLive(tester, api, attendance: [liveSheet(id: 'at1')]);
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/attendance/at1/check-in'), hasLength(1));

    // The earlier Home read now lands with stale done:false.
    slowHome!.complete(
      json(
        homeJson(
          live: [live('at1', kind: 'attendance', title: '點名', done: false)],
        ),
      ),
    );
    await tester.pumpAndSettle();

    c.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-live-done-at1')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-live-action-at1')), findsNothing);
    expect(api.calls('GET', '/me/home'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
