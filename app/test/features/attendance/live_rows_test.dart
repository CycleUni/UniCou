import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

const _wide = Size(1280, 1400);

Finder k(String key) => find.byKey(ValueKey(key));
Finder inRow(String uid, String text) => find.descendant(of: k('record-$uid'), matching: find.textContaining(text));

Map<String, dynamic> codes() {
  final now = DateTime.now().millisecondsSinceEpoch;
  return {
    'server_now': now,
    'step_ms': 10000,
    'grace_ms': 5000,
    'codes': [
      {'code': '120034', 'starts_at': now - 1000, 'ends_at': now + 9000},
    ],
  };
}

/// `attendance.updated` for one record; without [rev] as an older server sends it.
void change(FakeApi api, int seq, String uid, String status, {int? rev, String gps = 'none', String? leaveType, int needsReview = 0}) =>
    api.live.last.push(
      'attendance.updated',
      seq: seq,
      data: {
        'attendance_id': 'a1',
        'counts': {'on_time': 1, 'late': 0, 'absent': 1, 'leave': 0, 'out_of_range': 0, 'needs_review': needsReview, 'roster': 2},
        'changed': {
          'user_id': uid,
          'status': status,
          'gps_flag': gps,
          if (rev != null) ...{'rev': rev, 'checked_in_at': status == 'absent' ? null : 1798003581663, 'leave_type': leaveType},
        },
      },
    );

void main() {
  testWidgets('changes that arrive while the projected code covers the console are in the rows afterwards', (tester) async {
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1'), recordJson('u2', seat: 2), recordJson('u3', seat: 3)]),
      'GET /attendance/a1/code': (o) async => json(codes()),
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api, attendance: [liveSheet(code: true)]);
    await tester.tap(k('show-code'));
    await tester.pumpAndSettle();
    change(api, 2, 'u1', 'on_time', rev: 1);
    change(api, 3, 'u2', 'late', rev: 1);
    change(api, 4, 'u3', 'leave', rev: 2, leaveType: '公假');
    await tester.pumpAndSettle();
    await tester.tap(k('projector-close'));
    await tester.pumpAndSettle();
    expect(inRow('u1', '準時'), findsOneWidget);
    expect(inRow('u2', '遲到'), findsOneWidget);
    expect(inRow('u3', '請假'), findsOneWidget);
    expect(inRow('u3', '公假'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  /// The console on an open sheet whose records the test answers one read at a time.
  Future<(FakeApi, List<Completer<FakeResponse>>)> held(WidgetTester tester) async {
    final reads = <Completer<FakeResponse>>[];
    final api = await signedInApi({
      ...attendanceRoutes(),
      'GET /attendance/a1/records': (o) {
        reads.add(Completer());
        return reads.last.future;
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide, settle: false);
    await connectLive(tester, api, attendance: [liveSheet()], settle: false);
    return (api, reads);
  }

  FakeResponse page(List<Map<String, dynamic>> rows) => json({'results': rows, 'next_cursor': null, 'phase': 'open', 'counts': null});

  testWidgets('the first override after a check-in sends the rev the check-in made', (tester) async {
    final sent = <Object?>[];
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1')]),
      'PATCH /attendance/a1/records/u1': (o) async {
        sent.add(bodyOf(o)['rev']);
        return json({'user_id': 'u1', 'status': 'late', 'gps_flag': 'none', 'rev': 2});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api, attendance: [liveSheet()]);
    change(api, 2, 'u1', 'on_time', rev: 1);
    await tester.pumpAndSettle();
    await tester.tap(k('record-u1'));
    await tester.pumpAndSettle();
    await tester.tap(k('set-late'));
    await tester.pumpAndSettle();
    expect(sent, [1]);
    // The event of a change older than what the row shows changes nothing.
    change(api, 3, 'u1', 'on_time', rev: 1);
    await tester.pumpAndSettle();
    expect(inRow('u1', '遲到'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change that arrives with the override sheet open does not change the rev it sends', (tester) async {
    final sent = <Object?>[];
    final api = await signedInApi({
      ...attendanceRoutes(records: [recordJson('u1')]),
      'PATCH /attendance/a1/records/u1': (o) async {
        sent.add(bodyOf(o)['rev']);
        return FakeResponse.error(409, 'common.errConflict');
      },
    });
    await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide);
    await connectLive(tester, api, attendance: [liveSheet()]);
    await tester.tap(k('record-u1'));
    await tester.pumpAndSettle();
    change(api, 2, 'u1', 'on_time', rev: 1);
    await tester.pumpAndSettle();
    await tester.tap(k('set-absent'));
    await tester.pumpAndSettle();
    expect(sent, [0]);
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    expect(inRow('u1', '準時'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change that arrives during a read is not lost when the read answers with older rows', (tester) async {
    final (api, reads) = await held(tester);
    change(api, 2, 'u1', 'on_time', rev: 1);
    change(api, 3, 'u2', 'late');
    await pumpFrames(tester);
    reads.single.complete(page([recordJson('u1'), recordJson('u2', seat: 2)]));
    await pumpFrames(tester);
    expect(inRow('u1', '準時'), findsOneWidget);
    expect(inRow('u2', '遲到'), findsOneWidget, reason: 'without a rev: newer than the read');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an answer newer than the change wins', (tester) async {
    final (api, reads) = await held(tester);
    change(api, 2, 'u1', 'on_time', rev: 1);
    await pumpFrames(tester);
    reads.single.complete(page([recordJson('u1', status: 'late', rev: 2)]));
    await pumpFrames(tester);
    expect(inRow('u1', '遲到'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a hint that arrives during a read is read afterwards', (tester) async {
    final (api, reads) = await held(tester);
    api.live.last.push('course.changed', seq: 2, data: {'course_id': 'c1', 'scope': 'attendance', 'id': 'a1'});
    await pumpFrames(tester);
    expect(reads, hasLength(1));
    reads[0].complete(page([recordJson('u1')]));
    await pumpFrames(tester);
    expect(reads, hasLength(2));
    reads[1].complete(page([recordJson('u1', status: 'leave', rev: 1)]));
    await pumpFrames(tester);
    expect(inRow('u1', '請假'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the rows are read again after the socket came back', (tester) async {
    final (api, reads) = await held(tester);
    reads[0].complete(page([recordJson('u1')]));
    await pumpFrames(tester);
    api.live.last.serverClose(1006);
    await tester.pump(const Duration(seconds: 6));
    api.live.last.open();
    await pumpFrames(tester);
    expect(reads, hasLength(2));
    reads[1].complete(page([recordJson('u1', status: 'late', rev: 3)]));
    await pumpFrames(tester);
    expect(inRow('u1', '遲到'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one more record to review: the list is read again, a burst at most once per gap', (tester) async {
    final (api, reads) = await held(tester);
    reads[0].complete(page([recordJson('u1', status: 'on_time', rev: 1), recordJson('u2', seat: 2)]));
    await pumpFrames(tester);
    change(api, 2, 'u2', 'on_time', rev: 1, needsReview: 2);
    await pumpFrames(tester);
    change(api, 3, 'u2', 'on_time', rev: 1, needsReview: 3);
    await pumpFrames(tester);
    expect(reads, hasLength(1), reason: 'inside the gap of the first read');
    await tester.pump(const Duration(seconds: 3));
    expect(reads, hasLength(2));
    // The earlier student of the shared device is flagged too, which no event said.
    reads[1].complete(
      page([
        recordJson('u1', status: 'on_time', rev: 1, reasons: ['shared_device']),
        recordJson('u2', status: 'on_time', rev: 1, seat: 2, reasons: ['shared_device']),
      ]),
    );
    await pumpFrames(tester);
    expect(inRow('u1', '同一裝置有多人簽到'), findsOneWidget);
    expect(inRow('u2', '同一裝置有多人簽到'), findsOneWidget);
    // Fewer to review says nothing new.
    change(api, 4, 'u2', 'on_time', rev: 2, gps: 'confirmed', needsReview: 1);
    await tester.pump(const Duration(seconds: 12));
    expect(reads, hasLength(2));
    expect(inRow('u2', '同一裝置有多人簽到'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
