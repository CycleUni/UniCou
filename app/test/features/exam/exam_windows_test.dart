import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_builder_test.dart' show staffApi, tapKey, typeIn;
import 'exam_fixtures.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

Map<String, Object?> windowJson(
  String uid,
  String name, {
  int? seat,
  int? extraSec,
  int? multiplierPct,
  int? makeupStartsAt,
  int? makeupEndsAt,
  String state = 'class',
  int? myEndsAt,
  bool pending = true,
  int rev = 1,
}) => {
  'user_id': uid,
  'run_no': 1,
  'extra_sec': extraSec,
  'multiplier_pct': multiplierPct,
  'makeup_starts_at': makeupStartsAt,
  'makeup_ends_at': makeupEndsAt,
  'reason': 'accommodation',
  'note': null,
  'rev': rev,
  'state': state,
  'my_ends_at': myEndsAt,
  'pending': pending,
  'display_name': name,
  'seat_no': seat,
  'student_no': null,
  'active': true,
  'submission_status': 'in_progress',
};

Map<String, Object?> windowsJson(
  List<Map<String, Object?>> results, {
  String status = 'ready',
  int? generalEndedAt,
  bool makeupOpen = false,
}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'status': status,
  'general_ended_at': generalEndedAt,
  'makeup_open': makeupOpen,
  'first_revealed_at': null,
  'pending_count': results.where((r) => r['pending'] == true).length,
  'active_count': 0,
  'results': results,
};

Map<String, Object?> memberJson(String id, String name, int seat) => {
  'user_id': id,
  'display_name': name,
  'email': '$id@school.edu',
  'student_no': 'S$seat',
  'seat_no': seat,
  'course_role': 'student',
  'activated': true,
};

final _members = {
  'GET /courses/c1/members': (RequestOptions o) async => json({
    'results': [memberJson('s1', '學生甲', 1), memberJson('s2', '學生乙', 2), memberJson('s3', '學生丙', 3)],
    'next_cursor': null,
  }),
};

Map<String, dynamic> timedExam({String status = 'ready'}) => {...examJson(status: status), 'duration_sec': 3000};

void main() {
  group('windows page (T-EXAM-14)', () {
    testWidgets('lists who has individual time; several students at once go through bulk and warn about replacing', (tester) async {
      Map<String, dynamic>? bulk;
      final api = await staffApi({
        ..._members,
        'GET /activities/q1': (o) async => json(timedExam()),
        'GET /activities/q1/windows': (o) async => json(windowsJson([windowJson('s1', '學生甲', seat: 1, extraSec: 600)])),
        'POST /activities/q1/windows:bulk': (o) async {
          bulk = bodyOf(o);
          return json({'results': <Object>[]});
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(1100, 1400));
      expect(find.byKey(const ValueKey('exam-windows-table')), findsOneWidget);
      expect(find.text('延長 10 分鐘'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-windows-pending')), findsOneWidget);

      await tapKey(tester, 'exam-windows-add');
      // Nothing picked, nothing set: says why.
      await tapKey(tester, 'window-save');
      expect(find.byKey(const ValueKey('window-form-error')), findsOneWidget);
      await tapKey(tester, 'window-student-s1');
      await tapKey(tester, 'window-student-s2');
      expect(find.text('已選 2 位'), findsOneWidget);
      expect(find.byKey(const ValueKey('window-bulk-overwrite')), findsOneWidget);
      await typeIn(tester, 'window-minutes', '0');
      await tapKey(tester, 'window-save');
      expect(find.text('請輸入 1～180 的整數'), findsOneWidget);
      await typeIn(tester, 'window-minutes', '15');
      await tester.ensureVisible(find.byKey(const ValueKey('window-reason')));
      await tapKey(tester, 'window-reason');
      await tester.tap(find.text('請假').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'window-save');
      expect(bulk, {
        'user_ids': ['s1', 's2'],
        'extra_sec': 900,
        'multiplier_pct': null,
        'makeup_starts_at': null,
        'makeup_ends_at': null,
        'reason': 'leave',
      });
      expect(find.byKey(const ValueKey('exam-window-dialog')), findsNothing);
      expect(find.text('已儲存個別時段'), findsOneWidget);
    });

    testWidgets('editing one student sends its rev; a multiplier and a make-up period; the make-up-open hint', (tester) async {
      Map<String, dynamic>? put;
      final api = await staffApi({
        ..._members,
        'GET /activities/q1': (o) async => json(timedExam(status: 'closed')),
        'GET /activities/q1/windows': (o) async =>
            json(windowsJson([windowJson('s2', '學生乙', seat: 2, multiplierPct: 150, rev: 3)], status: 'closed', makeupOpen: true)),
        'PUT /activities/q1/windows/s2': (o) async {
          put = bodyOf(o);
          return json(windowJson('s2', '學生乙', rev: 4));
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(1100, 1400));
      expect(find.text('時間 ×150%'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-windows-makeup-open')), findsOneWidget);
      await tester.tap(find.text('時間 ×150%'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('window-student-fixed')), findsOneWidget);
      expect(find.byKey(const ValueKey('window-makeup-open-hint')), findsOneWidget);
      await typeIn(tester, 'window-multiplier', '153');
      await tapKey(tester, 'window-save');
      expect(find.text('請輸入 110～300 之間 5 的倍數'), findsOneWidget);
      await typeIn(tester, 'window-multiplier', '200');
      await tapKey(tester, 'window-makeup');
      // Default length: the paper's 50 minutes at 200%, at most 3 h.
      expect(find.widgetWithText(UTextField, '100'), findsOneWidget);
      await tapKey(tester, 'window-save');
      expect(put!['rev'], 3);
      expect(put!['multiplier_pct'], 200);
      expect(put!['extra_sec'], isNull);
      final starts = put!['makeup_starts_at'] as int;
      expect(put!['makeup_ends_at'], starts + 100 * 60000);
    });

    testWidgets('an untimed exam offers minutes only', (tester) async {
      final api = await staffApi({
        ..._members,
        'GET /activities/q1': (o) async => json({...examJson(status: 'ready'), 'duration_sec': null}),
        'GET /activities/q1/windows': (o) async => json(windowsJson([])),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(1100, 1400));
      expect(find.byKey(const ValueKey('exam-windows-empty')), findsOneWidget);
      await tapKey(tester, 'exam-windows-add');
      expect(find.byKey(const ValueKey('window-extra-minutes')), findsOneWidget);
      expect(find.byKey(const ValueKey('window-extra-multiplier')), findsNothing);
    });

    testWidgets('a refusal that names a student shows who', (tester) async {
      final api = await staffApi({
        ..._members,
        'GET /activities/q1': (o) async => json(timedExam(status: 'closed')),
        'GET /activities/q1/windows': (o) async => json(windowsJson([], status: 'closed')),
        'PUT /activities/q1/windows/s3': (o) async => FakeResponse.error(409, 'exam.errEverRevealed', extra: {'user_id': 's3'}),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(1100, 1400));
      await tapKey(tester, 'exam-windows-add');
      await tapKey(tester, 'window-student-s3');
      await typeIn(tester, 'window-minutes', '10');
      await tapKey(tester, 'window-save');
      expect(find.byKey(const ValueKey('exam-window-error')), findsOneWidget);
      expect(find.text('本輪結果曾公布，僅能縮短或刪除個別時段'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('exam-window-names')), matching: find.text('3 學生丙')), findsOneWidget);
    });

    testWidgets('phones: cards; removing asks first', (tester) async {
      final api = await staffApi({
        ..._members,
        'GET /activities/q1': (o) async => json(timedExam(status: 'open')),
        'GET /activities/q1/windows': (o) async => json(
          windowsJson([windowJson('s1', '學生甲', seat: 1, extraSec: 600, state: 'extended', myEndsAt: _now + 600000)], status: 'open'),
        ),
        'DELETE /activities/q1/windows/s1': (o) async => const FakeResponse(204),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/windows', size: const Size(390, 844));
      expect(find.byKey(const ValueKey('exam-windows-table')), findsNothing);
      expect(find.byKey(const ValueKey('exam-window-s1')), findsOneWidget);
      expect(find.textContaining('延時中'), findsOneWidget);
      await tapKey(tester, 'exam-window-s1-delete');
      await tapKey(tester, 'confirm-ok');
      expect(api.calls('DELETE', '/activities/q1/windows/s1'), hasLength(1));
    });
  });

  group('console (T-EXAM-14)', () {
    Future<FakeApi> consoleApi(Routes extra) => staffApi({
      ...activityRoutes(
        list: [
          {...activityRow(status: 'open'), 'kind': 'exam'},
        ],
      ),
      'GET /activities/q1': (o) async => json(examJson(status: 'open', endsAt: _now + 600000)),
      'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': statsJson(roster: 30)}),
      'POST /activities/q1/close': (o) async => json({'status': 'open', 'closed_at': null, 'general_ended_at': _now}),
      ...extra,
    });

    Future<void> openConsole(WidgetTester tester, FakeApi api) async {
      await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(900, 1600));
      await connectLive(
        tester,
        api,
        activities: [
          liveActivity(kind: 'exam', items: [examItem('i1')]),
        ],
      );
    }

    testWidgets('a make-up counts down to the end of its window, and offers no extra time for the class', (tester) async {
      final api = await consoleApi({
        'GET /activities/q1/windows': (o) async => json(
          windowsJson(
            [windowJson('s2', '學生乙', seat: 2, makeupStartsAt: _now - 60000, makeupEndsAt: _now + 1500000, state: 'makeup')],
            status: 'open',
            makeupOpen: true,
          ),
        ),
      });
      await openConsole(tester, api);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(ValueKey('cd-${_now + 1500000}')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-extend-30')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stop with students on extra time: end the class period or everyone (confirmed)', (tester) async {
      final api = await consoleApi({
        'GET /activities/q1/windows': (o) async =>
            json(windowsJson([windowJson('s1', '學生甲', seat: 1, extraSec: 600, myEndsAt: _now + 1200000)], status: 'open')),
      });
      await openConsole(tester, api);
      expect(find.byKey(const ValueKey('exam-console-pending')), findsOneWidget);
      await tapKey(tester, 'live-stop');
      expect(find.byKey(const ValueKey('exam-stop-dialog')), findsOneWidget);
      expect(find.textContaining('1 學生甲'), findsOneWidget);
      await tapKey(tester, 'exam-stop-class');
      expect(api.calls('POST', '/activities/q1/close').map(bodyOf).toList(), [<String, dynamic>{}]);

      // Non-blocking stop goes back to Activities while keeping the exam open for extensions; reopen console.
      await tapKey(tester, 'activity-q1');
      await tapKey(tester, 'act-console');
      await tapKey(tester, 'live-stop');
      await tapKey(tester, 'exam-stop-everyone');
      await tapKey(tester, 'confirm-ok');
      expect(api.calls('POST', '/activities/q1/close').map(bodyOf).last, {'force': true});
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('once the class period is over, stop only ends it for everyone', (tester) async {
      final api = await consoleApi({
        'GET /activities/q1/windows': (o) async => json(
          windowsJson(
            [windowJson('s1', '學生甲', seat: 1, extraSec: 600, state: 'extended', myEndsAt: _now + 600000)],
            status: 'open',
            generalEndedAt: _now - 1000,
          ),
        ),
      });
      await openConsole(tester, api);
      expect(find.byKey(const ValueKey('exam-console-extended')), findsOneWidget);
      // The list itself is one tap away (no hover on phones) before stopping returns to Activities.
      await tapKey(tester, 'exam-console-extended');
      expect(find.byKey(const ValueKey('exam-windows-panel')), findsOneWidget);
      await tester.tap(find.byType(UBackButton).last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'live-stop');
      expect(find.text('班級時段已結束，仍有學生於延長時間作答。是否立即結束所有學生的作答？'), findsOneWidget);
      await tapKey(tester, 'confirm-ok');
      expect(api.calls('POST', '/activities/q1/close').map(bodyOf).single, {'force': true});
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('publishing with windows to come says whose', (tester) async {
      final api = await consoleApi({
        'GET /activities/q1/windows': (o) async => json(
          windowsJson([
            windowJson('s2', '學生乙', seat: 2, makeupStartsAt: _now + 3600000, makeupEndsAt: _now + 7200000, state: 'pending'),
          ], status: 'open'),
        ),
        'PATCH /activities/q1/live': (o) async => FakeResponse.error(
          409,
          'exam.errWindowsPending',
          extra: {
            'user_ids': ['s2'],
            'latest_end_at': _now + 7200000,
          },
        ),
      });
      await openConsole(tester, api);
      await tapKey(tester, 'live-reveal');
      expect(find.text('尚無法公布結果'), findsOneWidget);
      expect(find.text('2 學生乙'), findsOneWidget);
      expect(find.byKey(const ValueKey('exam-window-latest')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('reset with windows to come asks again and sends confirm_windows', (tester) async {
    var resets = 0;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(timedExam(status: 'closed')),
      'GET /activities/q1/windows': (o) async => json(
        windowsJson([
          windowJson('s2', '學生乙', seat: 2, makeupStartsAt: _now + 3600000, makeupEndsAt: _now + 7200000, state: 'pending'),
        ], status: 'closed'),
      ),
      'POST /activities/q1/reset': (o) async {
        resets++;
        if (bodyOf(o)['confirm_windows'] != true) {
          return FakeResponse.error(
            409,
            'exam.errWindowsPending',
            extra: {
              'user_ids': ['s2'],
              'latest_end_at': _now + 7200000,
            },
          );
        }
        return json(timedExam());
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(900, 1600));
    await connectLive(tester, api);
    await tapKey(tester, 'live-more');
    await tapKey(tester, 'live-reset');
    await tapKey(tester, 'confirm-ok');
    expect(find.byKey(const ValueKey('reset-windows-dialog')), findsOneWidget);
    expect(find.text('2 學生乙'), findsOneWidget);
    await tapKey(tester, 'reset-windows-confirm');
    expect(resets, 2);
    expect(api.calls('POST', '/activities/q1/reset').map(bodyOf).last, {'confirm_windows': true});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: a settled exam keeps results hidden while windows are pending', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(timedExam(status: 'closed')),
      'GET /activities/q1/stats': (o) async => json({'source': 'd1', 'phase': 'closed', 'stats': statsJson(roster: 30)}),
      'GET /activities/q1/windows': (o) async => json(
        windowsJson([
          windowJson('s2', '學生乙', seat: 2, makeupStartsAt: _now + 3600000, makeupEndsAt: _now + 7200000, state: 'pending'),
        ], status: 'closed'),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1/projector', settle: false, size: const Size(1280, 900));
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('projector-exam-pending')), findsOneWidget);
    expect(find.byKey(const ValueKey('projector-bars-i1')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('statistics: drawn items count who got them; make-ups to come are listed', (tester) async {
    final stats = examStatsJson();
    final items = (stats['items']! as List).cast<Map<String, Object?>>();
    items[0] = {...items[0], 'draw_group': 'g1', 'drawn_count': 2, 'assigned_submitted_count': 2};
    final students = (stats['students']! as List).cast<Map<String, Object?>>();
    students[2] = {...students[2], 'makeup_pending': true};
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(timedExam(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json({
        ...stats,
        'items': items,
        'students': students,
        'items_per_student': 1,
        'pending_windows': {
          'user_ids': ['s3'],
          'latest_end_at': _now + 3600000,
        },
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 2000));
    expect(find.text('2 份作答／抽到 2 人'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-stat-item-1-drawn')), findsNothing);
    expect(find.text('仍有 1 位學生的延時或補考尚未結束'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-student-s3-status'))).data, contains('待補考'));
  });

  testWidgets('stopping an exam nobody has extra time on is confirmed first', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(activity: examJson(status: 'open')),
      'GET /activities/q1/windows': (o) async => json(windowsJson(const [], status: 'open')),
      'POST /activities/q1/close': (o) async => json({'status': 'closing', 'closed_at': _now}),
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(1280, 1600));
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(kind: 'exam', items: [examItem('i1')]),
      ],
    );
    await tapKey(tester, 'live-stop');
    expect(find.textContaining('立即停止作答'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/close'), isEmpty);
    await tapKey(tester, 'live-stop');
    await tapKey(tester, 'confirm-ok');
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
}
