import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/realtime/live/activity.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';
import 'package:unicou_app/features/exam/exam_open.dart';
import 'package:unicou_app/features/exam/exam_windows.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_builder_test.dart' show staffApi, tapKey, typeIn;
import 'exam_fixtures.dart';
import 'exam_monitor_test.dart' show viewJson;
import 'exam_windows_test.dart' show memberJson, windowJson, windowsJson;

final _now = DateTime.now().millisecondsSinceEpoch;
const _hour = 3600000;

/// An exam whose time counts from each student's own start.
Map<String, dynamic> personalExam({
  String status = 'ready',
  int? durationSec = 1800,
  int? latestEndAt,
  int? endsAt,
  Map<String, Object?>? exam,
}) => {
  ...examJson(
    status: status,
    endsAt: endsAt,
    exam: {
      'shuffle_items': false,
      'shuffle_options': false,
      'multi_scoring': 'all_or_nothing',
      'monitor': true,
      'timing': 'personal',
      'latest_end_at': latestEndAt,
      ...?exam,
    },
  ),
  'duration_sec': durationSec,
};

/// The staff live state of a running [personalExam].
Map<String, Object?> livePersonal({int? durationSec = 1800, int? latestEndAt}) => {
  ...liveActivity(kind: 'exam', items: [examItem('i1')], endsAt: latestEndAt),
  'timing': 'personal',
  'duration_sec': durationSec,
  'latest_end_at': latestEndAt,
  'ends_at': latestEndAt,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Finder keyed(String k) => find.byKey(ValueKey(k));
  // The date field inside carries the same key.
  Finder latestEnd() => find.byWidgetPredicate((w) => w is UDateTimeField && w.key == const ValueKey('exam-latest-end'));
  String text(WidgetTester tester, String k) => tester.widget<Text>(keyed(k)).data!;

  group('exam editor', () {
    for (final (size, scale) in const [(Size(900, 2600), 1.0), (Size(360, 5000), 1.0), (Size(360, 8000), 2.0)]) {
      testWidgets('a new exam: own time, what students see, score after handing in (${size.width.toInt()} wide, x$scale)', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        Map<String, dynamic>? sent;
        final api = await staffApi({
          'POST /courses/c1/activities': (o) async {
            sent = bodyOf(o);
            return json(personalExam(), 201);
          },
        });
        await bootApp(tester, api, location: '/courses/c1/activities/new', size: size);
        expect(keyed('act-allow-revise'), findsOneWidget);
        expect(keyed('exam-timing'), findsNothing);
        await tester.tap(find.text('考卷'));
        await tester.pumpAndSettle();
        // A handed-in exam is final: no such switch.
        expect(keyed('act-allow-revise'), findsNothing);
        expect(tester.widget<USegmented<String>>(keyed('exam-timing')).selected, 'personal');
        expect(text(tester, 'exam-timing-hint'), contains('晚開始的學生也有完整的作答時間'));
        expect(latestEnd(), findsOneWidget);
        expect(tester.widget<USwitchRow>(keyed('exam-score-on-submit')).value, isFalse);
        expect(tester.takeException(), isNull);

        await tapKey(tester, 'exam-score-on-submit');
        await tapKey(tester, 'exam-review');
        await tester.tap(find.text('僅總分').last);
        await tester.pumpAndSettle();
        expect(text(tester, 'exam-review-hint'), contains('僅可查看總分'));

        // The class choice has no latest end of its own.
        await tester.ensureVisible(find.text('全班同時結束'));
        await tester.tap(find.text('全班同時結束'));
        await tester.pumpAndSettle();
        expect(latestEnd(), findsNothing);
        expect(text(tester, 'exam-timing-hint'), contains('晚開始的學生時間較少'));

        await typeIn(tester, 'act-title', '期中考');
        await typeIn(tester, 'act-prompt', '說明理由');
        await typeIn(tester, 'opt-0', '甲');
        await typeIn(tester, 'opt-1', '乙');
        await tapKey(tester, 'opt-correct-0');
        await tapKey(tester, 'act-save');
        expect(sent!['allow_revise'], false);
        expect(
          sent!['exam'],
          allOf(containsPair('timing', 'class'), containsPair('review', 'score'), containsPair('score_on_submit', true)),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a stored exam keeps its choice; a latest end that is over stops the save until it is cleared', (tester) async {
      Map<String, dynamic>? sent;
      final api = await staffApi({
        'GET /activities/q1': (o) async => json({...personalExam(latestEndAt: _now - _hour), 'allow_revise': true}),
        'PUT /activities/q1': (o) async {
          sent = bodyOf(o);
          return json(personalExam());
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2600));
      await tapKey(tester, 'act-save');
      expect(sent, isNull);
      expect(find.text('最晚結束時間必須晚於現在'), findsOneWidget);
      await tester.tap(find.descendant(of: latestEnd(), matching: find.byIcon(AppIcons.x)));
      await tester.pumpAndSettle();
      expect(find.text('最晚結束時間必須晚於現在'), findsNothing);
      await tapKey(tester, 'act-save');
      expect(sent!['allow_revise'], false);
      expect(sent!['exam'], allOf(containsPair('timing', 'personal'), containsPair('latest_end_at', null)));
    });

    testWidgets('no length: says there is no countdown; an old exam without the setting is the class one', (tester) async {
      final api = await staffApi({'GET /activities/q1': (o) async => json(personalExam(durationSec: null))});
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2600));
      expect(text(tester, 'exam-timing-hint'), startsWith('未限制作答時間：不倒數'));

      final old = await staffApi({'GET /activities/q1': (o) async => json(examJson(status: 'ready'))});
      await tester.pumpWidget(const SizedBox());
      await bootApp(tester, old, location: '/courses/c1/activities/q1', size: const Size(900, 2600));
      expect(tester.widget<USegmented<String>>(keyed('exam-timing')).selected, 'class');
    });

    testWidgets('all of it is fixed once the exam was opened', (tester) async {
      final api = await staffApi({'GET /activities/q1': (o) async => json(personalExam(status: 'closed', latestEndAt: _now - _hour))});
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2600));
      expect(tester.widget<USegmented<String>>(keyed('exam-timing')).onChanged, isNull);
      expect(tester.widget<USelect<String>>(keyed('exam-review')).onChanged, isNull);
      expect(tester.widget<USwitchRow>(keyed('exam-score-on-submit')).onChanged, isNull);
      expect(tester.widget<UDateTimeField>(latestEnd()).onChanged, isNull);
      expect(tester.widget<UDateTimeField>(latestEnd()).onClear, isNull);
    });
  });

  group('opening', () {
    test('only an exam with its own time and an end behind us needs a new one', () {
      Activity a(Map<String, dynamic> j) => Activity.fromJson(j);
      expect(examClassEndPassed(a(personalExam(latestEndAt: _now - 1)), _now), isTrue);
      expect(examClassEndPassed(a(personalExam(latestEndAt: _now + 1)), _now), isFalse);
      expect(examClassEndPassed(a(personalExam()), _now), isFalse);
      // Reopening: the end that held (added time included) counts.
      expect(examClassEndPassed(a(personalExam(status: 'closed', latestEndAt: _now - 1, endsAt: _now + 60000)), _now), isFalse);
      expect(examClassEndPassed(a(examJson(status: 'closed', endsAt: _now - 1)), _now), isFalse);
    });

    testWidgets('the server says the end is over: ask, then open with none', (tester) async {
      final api = await staffApi({
        ...activityRoutes(
          list: [
            {...activityRow(status: 'ready'), 'kind': 'exam'},
          ],
        ),
        'GET /activities/q1': (o) async => json(personalExam()),
        'POST /activities/q1/open': (o) async => bodyOf(o).containsKey('latest_end_at')
            ? json({'activity_id': 'q1', 'phase': 'open'})
            : FakeResponse.error(
                400,
                'common.errValidation',
                extra: {
                  'fields': {'latest_end_at': 'exam.validation.latestEndAt'},
                },
              ),
      });
      await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
      await tapKey(tester, 'bank-exams');
      await tapKey(tester, 'activity-q1');
      await tapKey(tester, 'act-play');
      expect(keyed('exam-class-end-dialog'), findsOneWidget);
      expect(keyed('exam-reopen-note'), findsNothing);
      await tester.tap(keyed('exam-class-end-open'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(api.calls('POST', '/activities/q1/open').map(bodyOf).toList(), [
        <String, dynamic>{},
        {'latest_end_at': null},
      ]);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reopening after the latest end asks first and says the clock is not reset; cancel leaves it closed', (tester) async {
      final api = await staffApi({
        ...activityRoutes(
          list: [
            {...activityRow(status: 'closed'), 'kind': 'exam'},
          ],
        ),
        'GET /activities/q1': (o) async => json(personalExam(status: 'closed', latestEndAt: _now - _hour, endsAt: _now - _hour)),
        'GET /activities/q1/windows': (o) async => json(windowsJson([], status: 'closed')),
        'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'phase': 'open'}),
      });
      await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(900, 1600));
      await connectLive(tester, api);
      await tapKey(tester, 'live-reopen');
      expect(keyed('exam-class-end-dialog'), findsOneWidget);
      expect(keyed('exam-reopen-note'), findsOneWidget);
      await tester.tap(find.descendant(of: keyed('exam-class-end-dialog'), matching: find.text('取消')));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/activities/q1/open'), isEmpty);
      expect(keyed('live-reopen'), findsOneWidget);
      await tapKey(tester, 'live-reopen');
      await tapKey(tester, 'exam-class-end-open');
      expect(api.calls('POST', '/activities/q1/open').map(bodyOf).toList(), [
        {'latest_end_at': null},
      ]);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('scheduling', () {
    testWidgets('names the class end, and a latest end before the opening can be cleared on the spot', (tester) async {
      final end = _now + 60000; // Before the default opening time.
      Map<String, dynamic>? saved;
      final api = await staffApi({
        ...activityRoutes(
          list: [
            {...activityRow(status: 'ready'), 'kind': 'exam'},
          ],
        ),
        'GET /activities/q1': (o) async => json(personalExam(latestEndAt: saved == null ? end : null)),
        'PUT /activities/q1': (o) async {
          saved = bodyOf(o);
          return json(personalExam());
        },
        'PUT /activities/q1/schedule': (o) async =>
            json({'activity_id': 'q1', 'status': 'scheduled', 'scheduled_open_at': _now + _hour, 'scheduled_close_at': null}),
      });
      await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
      await tapKey(tester, 'bank-exams');
      await tapKey(tester, 'activity-q1');
      await tapKey(tester, 'act-schedule');
      expect(find.text('整場開放時間（到時全班結束）'), findsOneWidget);
      expect(text(tester, 'schedule-exam-hint'), contains('每位學生的作答時間仍是 30 分鐘'));
      expect(find.text('最晚結束時間必須晚於開放時間'), findsOneWidget);
      await tapKey(tester, 'schedule-save');
      expect(api.calls('PUT', '/activities/q1/schedule'), isEmpty);

      await tester.tap(
        find.descendant(
          of: find.descendant(of: find.byType(UDialog), matching: latestEnd()),
          matching: find.byIcon(AppIcons.x),
        ),
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'schedule-save');
      expect(saved!['exam'], containsPair('latest_end_at', null));
      expect(saved!.containsKey('items'), isFalse);
      expect(api.calls('PUT', '/activities/q1/schedule'), hasLength(1));
    });

    test('the end shown for a scheduled exam is the earlier of the two; none for the class timing', () {
      Activity a(Map<String, dynamic> j, int? close) =>
          Activity.fromJson({...j, 'status': 'scheduled', 'scheduled_open_at': _now, 'scheduled_close_at': close});
      expect(examClassEndOf(a(personalExam(latestEndAt: _now + 5), _now + 9)), _now + 5);
      expect(examClassEndOf(a(personalExam(latestEndAt: _now + 9), _now + 5)), _now + 5);
      expect(examClassEndOf(a(personalExam(), _now + 5)), _now + 5);
      expect(examClassEndOf(a(personalExam(), null)), isNull);
      expect(examClassEndOf(a(examJson(), _now + 5)), isNull);
    });
  });

  group('console', () {
    Future<FakeApi> openConsole(WidgetTester tester, {int? latestEndAt, Routes extra = const {}, Size size = const Size(900, 1600)}) async {
      final api = await staffApi({
        ...activityRoutes(
          list: [
            {...activityRow(status: 'open'), 'kind': 'exam'},
          ],
        ),
        'GET /activities/q1': (o) async => json(personalExam(status: 'open', latestEndAt: latestEndAt, endsAt: latestEndAt)),
        'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson(roster: 30)}),
        'GET /activities/q1/windows': (o) async => json(windowsJson([], status: 'open')),
        'POST /activities/q1/close': (o) async => json({'status': 'open', 'closed_at': null, 'general_ended_at': _now}),
        ...extra,
      });
      await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: size);
      await connectLive(tester, api, activities: [livePersonal(latestEndAt: latestEndAt)]);
      return api;
    }

    for (final size in const [Size(900, 1600), Size(360, 2400)]) {
      testWidgets('no class countdown: the length, the latest end, and that ends differ (${size.width.toInt()} wide)', (tester) async {
        final end = _now + 2 * _hour;
        final api = await openConsole(tester, latestEndAt: end, size: size);
        expect(keyed('cd-$end'), findsNothing);
        expect(text(tester, 'live-own-time'), '每人 30 分鐘 · 最晚 ${CourseZone.of('tw').shortDateTime(end)} 結束');
        if (size.width < 600) {
          // Phones: the notes and the extend buttons are behind the more button.
          await tester.tap(keyed('live-more'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(text(tester, 'live-own-time-note'), contains('每位學生的結束時間不同'));
        expect(find.text('每人加 60 秒'), findsOneWidget);
        expect(text(tester, 'live-extend-note'), contains('延長每位學生的作答時間'));
        expect(keyed('live-allow-revise'), findsNothing);
        expect(tester.takeException(), isNull);

        // Added time is in the length the server pushes.
        api.live.last.push(
          'activity.updated',
          seq: 2,
          data: {
            'activity_id': 'q1',
            'timing': 'personal',
            'duration_sec': 1860,
            'latest_end_at': end + 60000,
            'ends_at': end + 60000,
            'added_sec': 60,
          },
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(text(tester, 'live-own-time'), startsWith('每人 31 分鐘'));
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('without a latest end the length still can be extended', (tester) async {
      await openConsole(tester);
      expect(text(tester, 'live-own-time'), '每人 30 分鐘');
      expect(keyed('live-extend-60'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ending says what happens to students still writing', (tester) async {
      await openConsole(tester);
      await tapKey(tester, 'live-stop');
      expect(find.textContaining('含作答時間尚未結束者'), findsOneWidget);
      expect(find.textContaining('尚未開始的學生也無法作答'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ending with extra time held: the end each holder gets, not their own later one', (tester) async {
      await openConsole(
        tester,
        extra: {
          'GET /activities/q1/windows': (o) async =>
              json(windowsJson([windowJson('s1', '學生甲', seat: 1, extraSec: 600, myEndsAt: _now + 5 * _hour)], status: 'open')),
        },
      );
      await tapKey(tester, 'live-stop');
      expect(find.textContaining('其他學生將立即停止作答'), findsOneWidget);
      expect(find.text('結束，保留延長時間'), findsOneWidget);
      expect(find.textContaining(CourseZone.of('tw').shortDateTime(_now + 5 * _hour)), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('publishing while somebody still has time: names them from the roster', (tester) async {
      final api = await staffApi({
        ...activityRoutes(
          list: [
            {...activityRow(status: 'closed'), 'kind': 'exam'},
          ],
        ),
        'GET /activities/q1': (o) async => json(personalExam(status: 'closed')),
        'GET /activities/q1/windows': (o) async => json(windowsJson([], status: 'closed')),
        'GET /courses/c1/members': (o) async => json({
          'results': [memberJson('s7', '學生庚', 7)],
          'next_cursor': null,
        }),
        'PATCH /activities/q1/live': (o) async => FakeResponse.error(
          409,
          'exam.errWindowsPending',
          extra: {
            'user_ids': ['s7'],
            'latest_end_at': null,
          },
        ),
      });
      await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(900, 1600));
      await connectLive(tester, api);
      await tapKey(tester, 'live-reveal');
      if (keyed('confirm-ok').evaluate().isNotEmpty) await tapKey(tester, 'confirm-ok');
      expect(find.textContaining('部分學生的作答時間、延時或補考尚未結束'), findsOneWidget);
      expect(find.text('7 學生庚'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('projector: the length instead of a countdown nobody shares', (tester) async {
    final end = _now + 2 * _hour;
    for (final size in const [Size(1280, 720), Size(360, 700)]) {
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(personalExam(status: 'open', latestEndAt: end, endsAt: end)),
        'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson(roster: 30)}),
      });
      await bootApp(tester, api, location: '/courses/c1/live/q1/projector', settle: false, size: size);
      await connectLive(tester, api, activities: [livePersonal(latestEndAt: end)], settle: false);
      expect(text(tester, 'projector-own-time'), startsWith('每人 30 分鐘'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('monitor', () {
    test('rows and rule are read tolerantly', () {
      final old = MonitorView.fromJson(viewJson());
      expect([old.personal, old.durationSec, old.latestEndAt, old.students.first.endsAt], [false, null, null, null]);
      final v = MonitorView.fromJson({...viewJson(), 'timing': 'personal', 'duration_sec': 1800, 'latest_end_at': null});
      expect([v.personal, v.durationSec, v.latestEndAt], [true, 1800, null]);
    });

    for (final size in const [Size(1280, 1600), Size(360, 3000)]) {
      testWidgets('own time left, then time up without a hand-in (${size.width.toInt()} wide)', (tester) async {
        final v = viewJson(s3AwaySince: null);
        final end = _now + 10 * 60000;
        Map<String, Object?> view(int endsAt) => {
          ...v,
          'timing': 'personal',
          'duration_sec': 1800,
          'latest_end_at': null,
          'students': [
            for (final s in (v['students']! as List<Object?>).cast<Map<String, Object?>>())
              {...s, 'ends_at': s['user_id'] == 's2' ? endsAt : null},
          ],
        };
        var ends = end;
        final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/monitor': (o) async => json(view(ends))});
        await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: size);
        await connectLive(tester, api, settle: false);
        expect(text(tester, 'exam-monitor-own-time'), startsWith('每人 30 分鐘'));
        expect(text(tester, 'exam-monitor-student-s2-state'), '作答中');
        expect(keyed('cd-$end'), findsOneWidget);
        expect(keyed('exam-monitor-student-s2-time'), findsOneWidget);
        // Handed in or not entered: no time of their own to watch.
        expect(keyed('exam-monitor-student-s1-time'), findsNothing);
        expect(keyed('exam-monitor-student-s3-time'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());

        ends = _now - 60000;
        await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: size);
        await connectLive(tester, api, settle: false);
        expect(text(tester, 'exam-monitor-student-s2-state'), '時間到，未交卷');
        expect(keyed('exam-monitor-student-s2-time'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  testWidgets('extensions and make-ups: worded for a time of one\'s own', (tester) async {
    final end = _now + _hour;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(personalExam(status: 'open')),
      'GET /activities/q1/windows': (o) async => json(
        windowsJson([
          {...windowJson('s1', '學生甲', seat: 1, extraSec: 600), 'submission_status': 'not_started'},
          windowJson('s2', '學生乙', seat: 2, extraSec: 600, myEndsAt: end),
        ], status: 'open'),
      ),
      'GET /courses/c1/members': (o) async => json({
        'results': [memberJson('s3', '學生丙', 3)],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(1100, 1800));
    // No class period to be in: whether they started, and their own end.
    expect(find.text('班級時段'), findsNothing);
    expect(find.textContaining(CourseZone.of('tw').shortDateTime(end)), findsOneWidget);
    await tapKey(tester, 'exam-windows-add');
    await tapKey(tester, 'window-student-s3');
    await tapKey(tester, 'window-makeup');
    expect(text(tester, 'window-makeup-hint'), contains('自學生開始作答起算'));
    expect(find.text('補考時段長度（分鐘，最多 180）'), findsOneWidget);
  });

  test('live model: the timing fields, absent = the class, and an update without them keeps them', () {
    final a = LiveActivity.fromJson(livePersonal(latestEndAt: 5));
    expect([a.isPersonal, a.durationSec, a.latestEndAt], [true, 1800, 5]);
    expect(a.copyWith().durationSec, 1800);
    expect(LiveActivity.fromJson(liveActivity(kind: 'exam')).isPersonal, isFalse);
  });
}
