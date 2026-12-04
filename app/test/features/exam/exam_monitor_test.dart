import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

LiveEnvelope ev(String type, Map<String, dynamic> data) => LiveEnvelope(type: type, seq: 1, ts: 0, data: data);

Map<String, Object?> eventJson(String id, {String kind = 'leave', String user = 's1', int duration = 3000, bool suspicious = false}) => {
  'id': id,
  'kind': kind,
  'user_id': user,
  'display_name': user == 's1' ? '學生甲' : '學生乙',
  'seat_no': user == 's1' ? 1 : 2,
  'student_no': user == 's1' ? 'A001' : 'A002',
  'received_at': DateTime(2026, 12, 4, 10, 0, 5).millisecondsSinceEpoch,
  'left_at': kind == 'leave' ? DateTime(2026, 12, 4, 10, 0, 0).millisecondsSinceEpoch : null,
  'returned_at': kind == 'leave' ? DateTime(2026, 12, 4, 10, 0, 0).millisecondsSinceEpoch + duration : null,
  'duration_ms': kind == 'leave' ? duration : null,
  'suspicious': suspicious,
  'device_count': kind == 'multi_device' ? 2 : null,
  'client': 'web',
};

Map<String, Object?> viewJson({String status = 'open', List<Map<String, Object?>>? events}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'status': status,
  'suspicious_after_ms': 5000,
  'students': [
    {
      'user_id': 's1',
      'display_name': '學生甲',
      'seat_no': 1,
      'student_no': 'A001',
      'leave_count': 2,
      'suspicious_count': 1,
      'away_ms': 11000,
      'device_count': 2,
      'last_event_at': 1,
    },
    {
      'user_id': 's2',
      'display_name': '學生乙',
      'seat_no': 2,
      'student_no': 'A002',
      'leave_count': 3,
      'suspicious_count': 0,
      'away_ms': 4000,
      'device_count': 1,
      'last_event_at': 1,
    },
  ],
  'events':
      events ??
      [
        eventJson('e3', kind: 'multi_device'),
        eventJson('e2', duration: 8000, suspicious: true),
        eventJson('e1', user: 's2', duration: 1500),
      ],
  'truncated': false,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ExamMonitorReporter (S-EXAM-03)', () {
    late int now;
    late List<Map<String, Object?>> sent;
    late Object? fail;

    ExamMonitorReporter reporter() => ExamMonitorReporter(
      activityId: 'q1',
      userId: 's1',
      runNo: 1,
      deviceId: 'dev-a',
      client: 'web',
      clock: () => now,
      listen: false,
      send: (body) async {
        if (fail != null) throw fail!;
        sent.add(body);
      },
    );

    List<Object?> kinds() => [
      for (final b in sent)
        for (final e in b['events']! as List<Object?>) (e! as Map)['kind'],
    ];

    setUp(() {
      now = 1000;
      sent = [];
      fail = null;
    });

    test('open on start; away when leaving, one leave with both times when back', () async {
      final m = reporter();
      await m.start();
      expect(sent.single, containsPair('device_id', 'dev-a'));
      expect(kinds(), ['open']);
      now = 2000;
      m.onLifecycle(AppLifecycleState.hidden);
      m.onLifecycle(AppLifecycleState.paused); // still the same leave
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'away']);
      now = 9000;
      m.onLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      final leave = (sent.last['events']! as List<Object?>).single! as Map;
      expect(leave, containsPair('kind', 'leave'));
      expect(leave['left_at'], 2000);
      expect(leave['returned_at'], 9000);
      expect(m.pending, isEmpty);
      m.dispose();
    });

    test('weak network: kept (and persisted) until the server is reachable, then sent once', () async {
      fail = const AppError.network();
      final m = reporter();
      await m.start();
      now = 2000;
      m.onLifecycle(AppLifecycleState.inactive); // a blurred browser window counts as leaving
      now = 4000;
      m.onLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(m.pending.map((e) => e['kind']), ['open', 'leave']);
      final saved = jsonDecode((await SharedPreferences.getInstance()).getString('uc_exam_monitor_q1')!) as Map<String, dynamic>;
      expect((saved['events'] as List).length, 2);

      fail = null;
      m.onOnline();
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'leave']);
      expect(m.pending, isEmpty);
      expect((await SharedPreferences.getInstance()).getString('uc_exam_monitor_q1'), isNull);
      m.dispose();
    });

    test('a killed App that left the paper finishes the leave on the next start', () async {
      SharedPreferences.setMockInitialValues({
        'uc_exam_monitor_q1': jsonEncode({'user': 's1', 'run': 1, 'left_at': 500, 'events': <Object>[]}),
      });
      now = 7000;
      final m = reporter();
      await m.start();
      final events = (sent.single['events']! as List<Object?>).cast<Map<dynamic, dynamic>>();
      expect(events.map((e) => e['kind']), ['leave', 'open']);
      expect(events.first['left_at'], 500);
      expect(events.first['returned_at'], 7000);
      m.dispose();
    });

    test('the exam closed (409): the backlog is dropped and nothing more is reported', () async {
      fail = const AppError(code: 'exam.errMonitorClosed', status: 409);
      final m = reporter();
      await m.start();
      expect(m.pending, isEmpty);
      fail = null;
      m.onLifecycle(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      expect(sent, isEmpty);
      m.dispose();
    });
  });

  test('live state: away signals and stored events (T-EXAM-09)', () {
    var s = reduceLive(const LiveState(), ev('monitor.away', {'activity_id': 'q1', 'user_id': 's1', 'display_name': '學生甲', 'away': true}));
    expect(s.monitor['q1']!.away, {'s1': '學生甲'});
    s = reduceLive(s, ev('monitor.event', {'activity_id': 'q1', 'event': eventJson('e1', duration: 8000, suspicious: true)}));
    final m = s.monitor['q1']!;
    expect(m.rev, 1);
    expect(m.away, isEmpty);
    expect(m.latest!.durationMs, 8000);
    expect(m.latest!.suspicious, isTrue);
  });

  testWidgets('student paper: the recording notice and an open event with this device (S-EXAM-03)', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final items = [examItem('i1', withKey: false)];
    final api = await signedInApi({
      ...activityRoutes(role: 'student'),
      'GET /activities/q1': (o) async => json(examJson(student: true, items: items, endsAt: now + 600000, mySubmission: submissionJson())),
      'GET /activities/q1/my-response': (o) async => json({
        'source': 'live',
        'phase': 'open',
        'run_no': 1,
        'answer_mode': 'individual',
        'submission': submissionJson(),
        'results': <Object>[],
      }),
      'POST /activities/q1/monitor-events': (o) async {
        bodies.add(bodyOf(o));
        return json({'stored': 1, 'suspicious_after_ms': 5000});
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
    await connectLive(
      tester,
      api,
      activities: [liveActivity(kind: 'exam', endsAt: now + 600000, items: items)],
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-notice')), findsOneWidget);
    expect(find.textContaining('本考卷會記錄你離開作答畫面'), findsOneWidget);
    expect(bodies, isNotEmpty);
    expect(bodies.first['device_id'], isA<String>());
    expect((bodies.first['events'] as List).single, containsPair('kind', 'open'));
  });

  testWidgets('teacher log: totals, feed, sortable students, live away and refresh on a new event (T-EXAM-09)', (tester) async {
    var reads = 0;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1/monitor': (o) async {
        reads++;
        return json(viewJson());
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: const Size(1280, 1600));
    await connectLive(tester, api);
    expect(find.text('作答監控'), findsWidgets);
    expect(find.textContaining('超過 5 秒記為可疑'), findsOneWidget);
    expect(find.text('可疑 1 次'), findsOneWidget);
    expect(find.text('多裝置 1 人'), findsOneWidget);
    expect(find.textContaining('離開作答畫面 8 秒 · 裝置時間 10:00:00–10:00:08'), findsOneWidget);
    expect(find.textContaining('在第 2 台裝置開啟考卷'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-flag-e2')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-flag-e1')), findsNothing);

    // Live: someone leaves now.
    api.live.last.push('monitor.away', seq: 2, ts: 0, data: {'activity_id': 'q1', 'user_id': 's2', 'display_name': '學生乙', 'away': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-away-s2')), findsOneWidget);
    expect(find.text('離開中 1 人'), findsOneWidget);
    // Back: the stored event clears it and the log is read again.
    final before = reads;
    api.live.last.push(
      'monitor.event',
      seq: 3,
      ts: 0,
      data: {
        'activity_id': 'q1',
        'event': eventJson('e4', user: 's2'),
      },
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-away-s2')), findsNothing);
    expect(reads, before + 1);

    // By student: most suspicious first, then by time away when sorted on that column.
    await tester.tap(find.byKey(const ValueKey('exam-monitor-tab-students')));
    await tester.pumpAndSettle();
    double y(String uid) => tester.getTopLeft(find.byKey(ValueKey('exam-monitor-student-$uid-away'))).dy;
    expect(y('s1'), lessThan(y('s2')));
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-monitor-student-s1-away'))).data, '11 秒');
    await tester.tap(find.text('離開次數'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('離開次數'));
    await tester.pumpAndSettle();
    expect(y('s2'), lessThan(y('s1')));
  });

  testWidgets('after the exam closed the log stays readable, from exam statistics too', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/monitor': (o) async => json(viewJson(status: 'closed', events: const [])),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 1600));
    await tester.tap(find.byKey(const ValueKey('exam-stats-monitor')));
    await tester.pumpAndSettle();
    expect(find.text('目前沒有離開作答畫面或多裝置的紀錄'), findsOneWidget);
    expect(find.text('離開中 0 人'), findsNothing); // closed: no live "away"
  });
}
