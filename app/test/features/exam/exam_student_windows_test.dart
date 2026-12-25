import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_version.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';
import 'package:unicou_app/shared/widgets/app_update_dialog.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show draftOf, studentApi, tapKey;
import 'exam_fixtures.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

final _items = [examItem('i2', type: 'text', prompt: '說明理由', withKey: false), examItem('i1', prompt: '1+1=?', withKey: false)];

Map<String, dynamic> studentExam({
  String status = 'open',
  Map<String, Object?>? myWindow,
  int? myEndsAt,
  int? endsAt,
  String? endedReason,
  Map<String, Object?>? submission,
  bool withItems = true,
}) => {
  ...examJson(
    status: status,
    student: true,
    items: withItems ? _items : const [],
    endsAt: endsAt,
    mySubmission: submission ?? submissionJson(),
  ),
  'my_window': ?myWindow,
  'my_ends_at': ?myEndsAt,
  'ended_reason': ?endedReason,
  if (endedReason != null) 'results_pending': true,
};

Map<String, dynamic> liveExam({int? endsAt, Map<String, Object?>? myWindow, int? myEndsAt}) => {
  ...liveActivity(
    kind: 'exam',
    endsAt: endsAt,
    items: [
      examItem('i1', withKey: false),
      examItem('i2', type: 'text', withKey: false),
    ],
  ),
  'my_window': ?myWindow,
  'my_ends_at': ?myEndsAt,
};

Future<void> openPaper(WidgetTester tester, FakeApi api, {List<Object> live = const [], List<Object> extra = const []}) async {
  await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false, size: const Size(600, 1600), extra: extra.cast());
  await connectLive(tester, api, activities: live);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('student (T-EXAM-14)', () {
    testWidgets('extra time: the countdown runs to my own end and says the extension is included', (tester) async {
      final mine = {'state': 'class', 'ends_at': _now + 1200000, 'starts_at': null, 'extra_sec': 600};
      final api = await studentApi(
        const {},
        exam: studentExam(endsAt: _now + 600000, myWindow: mine, myEndsAt: _now + 1200000),
      );
      await openPaper(
        tester,
        api,
        live: [liveExam(endsAt: _now + 600000, myWindow: mine, myEndsAt: _now + 1200000)],
      );
      expect(find.byKey(const ValueKey('exam-extra-note')), findsOneWidget);
      expect(find.textContaining('10 分鐘'), findsWidgets);
      // My own end (20 minutes away), not the class's.
      expect(tester.widget<Countdown>(find.byType(Countdown)).endsAt, _now + 1200000);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('time up without a window: "answering time has ended", no paper', (tester) async {
      final api = await studentApi(
        const {},
        exam: studentExam(status: 'closed', endedReason: 'time_up', withItems: false),
      );
      await openPaper(tester, api);
      expect(find.byKey(const ValueKey('exam-time-up-card')), findsOneWidget);
      expect(find.text('作答時間已結束'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-text')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a make-up still to come shows when it begins', (tester) async {
      final starts = _now + 3 * 3600000;
      final api = await studentApi(
        const {},
        exam: studentExam(
          status: 'closed',
          withItems: false,
          myWindow: {'state': 'pending', 'starts_at': starts, 'ends_at': starts + 3600000, 'extra_sec': null},
        ),
      );
      await openPaper(tester, api);
      expect(find.byKey(const ValueKey('exam-makeup-pending')), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-makeup-starts')), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-text')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a draft restores only the items on my paper', (tester) async {
      SharedPreferences.setMockInitialValues({
        'uc_exam_draft_q1': jsonEncode({
          'user': 's1',
          'run': 1,
          'at': 0,
          'items': ['i2', 'i9'],
          'answers': {
            'i2': {'text': '我的草稿'},
            'i9': {'text': '不是我的題目'},
            'i1': {
              'options': ['i1b'],
            },
          },
        }),
      });
      final api = await studentApi(const {});
      await openPaper(tester, api, live: [liveExam(endsAt: _now + 600000)]);
      expect(find.text('我的草稿'), findsOneWidget);
      expect(find.text('不是我的題目'), findsNothing);
      // i1 was not on the paper the draft was written for: not restored either.
      await tester.enterText(find.byKey(const ValueKey('exam-text')), '我的草稿2');
      await tester.pump(const Duration(seconds: 2));
      final saved = await tester.runAsync(() => draftOf('q1'));
      expect((saved!['answers'] as Map).keys.toSet(), {'i2'});
      expect((saved['items'] as List).toSet(), {'i1', 'i2'});
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('App version (SDD §22.32.5)', () {
    test('X-UniCou-App value and the semver the server reads', () {
      expect(appHeaderValue(platform: 'ios', version: '0.1.0', buildNumber: '1'), 'ios/0.1.0+1');
      expect(appHeaderValue(platform: 'web', version: '0.1.0'), 'web/0.1.0');
      expect(appHeaderSemver('ios/0.1.0+1'), [0, 1, 0]);
      expect(appHeaderSemver('android/1.12.3-beta.1'), [1, 12, 3]);
      expect(appHeaderSemver('ios/1.2'), isNull);
    });

    testWidgets('426 on opening the paper: the notice; the Web reloads', (tester) async {
      var reloads = 0;
      final api = await studentApi({
        'GET /activities/q1': (o) async => FakeResponse.error(426, 'exam.errAppUpdateRequired', extra: {'min_version': '0.2.0'}),
      });
      await openPaper(tester, api, extra: [appUpdaterProvider.overrideWithValue(AppUpdater(web: true, reload: () => reloads++))]);
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/activities/q1').last.headers['X-UniCou-App'], 'ios/0.1.0+1');
      expect(find.byKey(const ValueKey('app-update-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-update-min')), findsOneWidget);
      await tapKey(tester, 'app-update-reload');
      expect(reloads, 1);
      expect(find.byKey(const ValueKey('exam-update-required')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('426 in the App: the store page when one is set', (tester) async {
      final opened = <Uri>[];
      final api = await studentApi({
        'GET /activities/q1': (o) async => FakeResponse.error(426, 'exam.errAppUpdateRequired', extra: {'min_version': '0.2.0'}),
      });
      await openPaper(
        tester,
        api,
        extra: [
          appUpdaterProvider.overrideWithValue(
            AppUpdater(web: false, storeUrl: 'https://apps.example.com/unicou', open: (u) async => opened.add(u)),
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-update-reload')), findsNothing);
      await tapKey(tester, 'app-update-store');
      expect(opened.single.toString(), 'https://apps.example.com/unicou');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('proctoring on phones (SDD §22.32.5)', () {
    test('a phone going inactive (notification shade, call banner) is nothing; on the Web it is a blur, not a leave', () async {
      final sent = <Object?>[];
      // Without the signs of life (`beat`): one goes with `open`.
      List<Object?> kinds() => [
        for (final e in sent.cast<Map<Object?, Object?>>())
          if (e['kind'] != 'beat') e['kind'],
      ];
      var now = 1000;
      ExamMonitorReporter make({required bool web}) => ExamMonitorReporter(
        activityId: web ? 'q2' : 'q1',
        userId: 's1',
        runNo: 1,
        deviceId: 'dev',
        device: (client: web ? 'web' : 'ios', os: 'ios', browser: null),
        clock: () => now,
        listen: false,
        send: (body) async => sent.addAll(body['events']! as List<Object?>),
      );
      final phone = make(web: false);
      await phone.start();
      now = 2000;
      phone.onLifecycle(AppLifecycleState.inactive);
      now = 3000;
      phone.onLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open']);
      phone.onLifecycle(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'away']);
      phone.dispose();

      sent.clear();
      final web = make(web: true);
      await web.start();
      web.onLifecycle(AppLifecycleState.inactive);
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open']);
      web.onLifecycle(AppLifecycleState.resumed);
      web.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'blur']);
    });
  });

  test('live state: exam.window moves my own deadline and ends my paper', () {
    var s = reduceLive(
      const LiveState(),
      LiveEnvelope(
        type: 'snapshot',
        seq: 1,
        ts: 0,
        data: {
          'activities': [
            liveExam(endsAt: 1000, myWindow: {'state': 'class', 'ends_at': 1000}, myEndsAt: 1000),
          ],
        },
      ),
    );
    expect(s.activities['q1']!.studentEndsAt, 1000);
    s = reduceLive(
      s,
      LiveEnvelope(
        type: 'exam.window',
        seq: 2,
        ts: 0,
        data: {'activity_id': 'q1', 'run_no': 1, 'user_id': 's1', 'state': 'extended', 'my_ends_at': 5000},
      ),
    );
    expect(s.activities['q1']!.myEndsAt, 5000);
    expect(s.activities['q1']!.phase, 'open');
    expect(s.examWindows['q1']!.serial, 1);
    s = reduceLive(
      s,
      LiveEnvelope(
        type: 'exam.window',
        seq: 3,
        ts: 0,
        data: {'activity_id': 'q1', 'run_no': 1, 'user_id': 's1', 'state': 'ended', 'my_ends_at': null},
      ),
    );
    expect(s.activities['q1']!.phase, 'closed');
    expect(s.activities['q1']!.endedReason, 'time_up');
    expect(s.examWindows['q1']!.serial, 2);
  });
}
