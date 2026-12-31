import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const _bulk = '/attendance/a1/records:bulk';
const _undo = '/attendance/a1/records:bulk-undo';
const _records = '/attendance/a1/records';

Finder k(String key) => find.byKey(ValueKey(key));

/// Sheet a1: u1 came, u2 and u3 are untouched absences, staff said u4 was absent.
Future<FakeApi> _serve(WidgetTester tester, {String phase = 'closed', bool archived = false, Size? size, Routes more = const {}}) async {
  var rows = [
    recordJson('u1', status: 'on_time', rev: 1),
    recordJson('u2', source: 'system', seat: 2),
    recordJson('u3', source: 'system', seat: 3),
    recordJson('u4', source: 'staff', rev: 1, seat: 4),
  ];
  Map<String, dynamic> set(Map<String, dynamic> r, String status, String source, int rev) => {
    ...r,
    'status': status,
    'source': source,
    'rev': rev,
  };
  final api = await signedInApi({
    ...attendanceRoutes(),
    if (archived)
      ...courseRoutes(
        detail: {
          ...courseDetail(role: 'owner'),
          'archived_at': 1,
        },
      ),
    'GET /attendance/a1': (o) async => json(sheetJson(status: phase)),
    'GET $_records': (o) async => json({'results': rows, 'next_cursor': null, 'phase': phase, 'counts': null, 'source': 'd1'}),
    'POST $_bulk': (o) async {
      rows = [for (final r in rows) r['source'] == 'system' ? set(r, 'on_time', 'staff', 1) : r];
      return json({
        'changed': [
          {'user_id': 'u2', 'rev': 1},
          {'user_id': 'u3', 'rev': 1},
        ],
      });
    },
    'POST $_undo': (o) async {
      rows = [
        for (final r in rows) ['u2', 'u3'].contains(r['user_id']) ? set(r, 'absent', 'system', 2) : r,
      ];
      return json({'reverted': 2});
    },
    ...more,
  });
  await bootApp(tester, api, location: '/courses/c1/attendance/a1', size: size ?? const Size(1280, 900));
  await tester.pumpAndSettle();
  return api;
}

Future<void> _mark(WidgetTester tester) async {
  await tester.tap(k('mark-rest'));
  await tester.pumpAndSettle();
  await tester.tap(k('confirm-ok'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('asks first and names the count; then the rows are read again and Undo sends back exactly what was changed', (tester) async {
    final api = await _serve(tester);
    expect(find.descendant(of: k('mark-rest'), matching: find.textContaining('2')), findsOneWidget);
    await tester.tap(k('mark-rest'));
    await tester.pumpAndSettle();
    expect(find.textContaining('有 2 位未到的學生'), findsOneWidget);
    expect(api.calls('POST', _bulk), isEmpty);
    await tester.tap(k('confirm-ok'));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', _bulk).single), {'status': 'on_time'});
    expect(api.calls('GET', _records), hasLength(2));
    expect(find.descendant(of: k('record-u2'), matching: find.text('準時')), findsOneWidget);
    expect(k('mark-rest'), findsNothing);
    expect(find.text('已將 2 位學生記為準時'), findsOneWidget);

    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', _undo).single), {
      'records': [
        {'user_id': 'u2', 'rev': 1},
        {'user_id': 'u3', 'rev': 1},
      ],
    });
    expect(find.descendant(of: k('record-u2'), matching: find.text('未到')), findsOneWidget);
    expect(k('mark-rest'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('a student who has left the class is not counted, and does not keep the button there', (tester) async {
    final left = recordJson('u3', source: 'system', seat: 3, inClass: false);
    var rows = [recordJson('u2', source: 'system', seat: 2, inClass: true), left];
    await _serve(
      tester,
      more: {
        'GET $_records': (o) async => json({'results': rows, 'next_cursor': null, 'phase': 'closed', 'counts': null, 'source': 'd1'}),
        'POST $_bulk': (o) async {
          rows = [recordJson('u2', status: 'on_time', source: 'staff', rev: 1, seat: 2, inClass: true), left];
          return json({
            'changed': [
              {'user_id': 'u2', 'rev': 1},
            ],
          });
        },
      },
    );
    expect(find.descendant(of: k('mark-rest'), matching: find.textContaining('1')), findsOneWidget);
    await _mark(tester);
    expect(k('record-u3'), findsOneWidget);
    expect(k('mark-rest'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('an Undo that failed can be tried again', (tester) async {
    var tries = 0;
    final api = await _serve(
      tester,
      more: {
        'POST $_undo': (o) async => ++tries == 1 ? FakeResponse.error(409, 'attendance.errSettling') : json({'reverted': 2}),
      },
    );
    await _mark(tester);
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    final sent = api.calls('POST', _undo);
    expect(sent, hasLength(2));
    expect(bodyOf(sent.last), bodyOf(sent.first));
    expect(find.text('重試'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('the history reads its counts again after a correction, also without the channel: a phone, two panes', (tester) async {
    for (final size in [const Size(390, 844), const Size(1280, 900)]) {
      final api = await signedInApi({
        ...attendanceRoutes(history: [sheetJson(id: 'a1')]),
        'GET /attendance/a1': (o) async => json(sheetJson()),
        'GET $_records': (o) async => json({
          'results': [recordJson('u2', source: 'system')],
          'next_cursor': null,
          'phase': 'closed',
          'counts': null,
          'source': 'd1',
        }),
        'POST $_bulk': (o) async => json({
          'changed': [
            {'user_id': 'u2', 'rev': 1},
          ],
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/attendance', size: size);
      await tester.pumpAndSettle();
      await tester.tap(k('sheet-a1'));
      await tester.pumpAndSettle();
      int reads() => api.calls('GET', '/courses/c1/attendance').length;
      final before = reads();
      await _mark(tester);
      if (size.width < 600) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(k('sheet-a1'), findsOneWidget);
      expect(reads(), before + 1, reason: '$size');
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('saying no changes nothing', (tester) async {
    final api = await _serve(tester);
    await tester.tap(k('mark-rest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', _bulk), isEmpty);
    expect(k('mark-rest'), findsOneWidget);
  });

  testWidgets('two quick presses ask once, and nothing more is sent while the answer is on its way', (tester) async {
    final answer = Completer<FakeResponse>();
    final api = await _serve(tester, more: {'POST $_bulk': (o) => answer.future});
    await tester.tap(k('mark-rest'));
    await tester.tap(k('mark-rest'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(k('confirm-ok'), findsOneWidget);
    await tester.tap(k('confirm-ok'));
    await pumpFrames(tester);
    await tester.tap(k('mark-rest'));
    await pumpFrames(tester);
    expect(k('confirm-ok'), findsNothing);
    answer.complete(json({'changed': <Object>[]}));
    await tester.pumpAndSettle();
    expect(api.calls('POST', _bulk), hasLength(1));
    expect(find.text('沒有需要更改的紀錄'), findsOneWidget);
    expect(find.text('復原'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('a refusal is shown and the rows are read again', (tester) async {
    final api = await _serve(tester, more: {'POST $_bulk': (o) async => FakeResponse.error(409, 'attendance.errSettling')});
    await _mark(tester);
    expect(api.calls('GET', _records), hasLength(2));
    expect(find.textContaining('結算'), findsWidgets);
    expect(find.text('復原'), findsNothing);
  });

  testWidgets('Undo says when some were changed since; it works after the page was left', (tester) async {
    final api = await _serve(
      tester,
      more: {
        'POST $_undo': (o) async => json({'reverted': 1}),
      },
    );
    await _mark(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(k('record-u2'), findsNothing);
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', _undo), hasLength(1));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('其餘在這之後已有更改'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('only a closed sheet of a running course with an absence nobody has touched', (tester) async {
    Future<void> gone() async {
      expect(k('record-u4'), findsOneWidget);
      expect(k('mark-rest'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }

    await _serve(tester, phase: 'open');
    await gone();
    await _serve(tester, archived: true);
    await gone();
    await _serve(
      tester,
      more: {
        'GET $_records': (o) async => json({
          'results': [recordJson('u4', source: 'staff', rev: 1)],
          'next_cursor': null,
          'phase': 'closed',
          'counts': null,
          'source': 'd1',
        }),
      },
    );
    await gone();
  });

  testWidgets('a record corrected by hand is no longer among the rest', (tester) async {
    await _serve(
      tester,
      more: {
        'PATCH /attendance/a1/records/u2': (o) async =>
            json({'user_id': 'u2', 'status': 'absent', 'leave_type': null, 'gps_flag': 'none', 'source': 'staff', 'rev': 1}),
      },
    );
    await tester.tap(k('record-u2'));
    await tester.pumpAndSettle();
    await tester.tap(k('set-absent'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: k('mark-rest'), matching: find.textContaining('1')), findsOneWidget);
  });

  testWidgets('history: a closed sheet says how many of each; without counts the text of before', (tester) async {
    for (final (size, scale) in [(const Size(360, 780), 1.0), (const Size(360, 1400), 2.0)]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await signedInApi(
        attendanceRoutes(
          history: [
            sheetJson(id: 'a1', counts: {'on_time': 27, 'late': 2, 'absent': 1, 'leave': 0}),
            sheetJson(id: 'a2', records: 28),
          ],
        ),
      );
      await bootApp(tester, api, location: '/courses/c1/attendance', size: size);
      await tester.pumpAndSettle();
      Finder row(String id, String text) => find.descendant(of: k('sheet-$id'), matching: find.textContaining(text));
      for (final part in ['準時 27', '遲到 2', '未到 1', '請假 0']) {
        expect(row('a1', part), findsOneWidget);
      }
      expect(row('a1', '30 筆'), findsNothing);
      expect(row('a2', '28 筆'), findsOneWidget);
      expect(row('a2', '準時'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
