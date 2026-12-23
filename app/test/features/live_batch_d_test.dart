// Batch D live hints (docs/02-SDD.md 9.4.6): a screen that is open reads once on `course.changed`; one that is not open reads
// nothing; costly reads keep a minimum interval; a form being edited is not overwritten; exports no longer poll.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/features/attendance/attendance_summary_page.dart' show attendanceSummaryMinInterval;
import 'package:unicou_app/features/exports/exports_page.dart' show exportSafetyPoll;

import '../helpers/attendance_fixtures.dart';
import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';
import 'attendance/records_test.dart' show summaryRow;
import 'exports/exports_test.dart' show exportRoutes, jobJson;

void hint(FakeApi api, String scope, {String? id}) =>
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': scope, 'id': ?id});

Map<String, Object?> summaryBody() => {
  'closed_sessions': 4,
  'results': [summaryRow('u1', 1, onTime: 4)],
};

void main() {
  testWidgets('attendance summary: a hint reads it once; a hint of another scope does not; closed, nothing is read', (tester) async {
    final api = await signedInApi({...attendanceRoutes(), 'GET /courses/c1/attendance/summary': (o) async => json(summaryBody())});
    await bootApp(tester, api, location: '/courses/c1/attendance', size: const Size(1280, 900));
    await connectLive(tester, api);
    // The console is open, the summary is not: a hint reads the sheets, never the summary.
    hint(api, 'attendance');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/attendance/summary'), isEmpty);

    await tester.tap(find.byKey(const ValueKey('attendance-summary')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/attendance/summary'), hasLength(1));
    hint(api, 'groups');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/attendance/summary'), hasLength(1));
    hint(api, 'attendance', id: 'a1');
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/attendance/summary'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('attendance summary: reads keep the minimum interval; the last hint is read when it is up', (tester) async {
    final saved = liveMinInterval;
    liveMinInterval = (d) => d;
    addTearDown(() => liveMinInterval = saved);
    final api = await signedInApi({...attendanceRoutes(), 'GET /courses/c1/attendance/summary': (o) async => json(summaryBody())});
    await bootApp(tester, api, location: '/courses/c1/attendance/summary', size: const Size(1280, 900));
    await connectLive(tester, api);
    int reads() => api.calls('GET', '/courses/c1/attendance/summary').length;
    expect(reads(), 1);
    hint(api, 'attendance');
    await tester.pumpAndSettle();
    expect(reads(), 2); // the first one is read at once
    hint(api, 'attendance');
    hint(api, 'attendance');
    await tester.pumpAndSettle();
    expect(reads(), 2); // inside the interval: kept, not read
    await tester.pump(attendanceSummaryMinInterval);
    await tester.pumpAndSettle();
    expect(reads(), 3); // exactly one for the whole burst
    await tester.pump(attendanceSummaryMinInterval * 2);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(attendanceSummaryMinInterval);
  });

  testWidgets('exports: no polling while pending; the hint reads it; one slow safety read otherwise', (tester) async {
    var jobs = [jobJson('e1', status: 'queued')];
    final api = await signedInApi({...exportRoutes(() => jobs), ...liveTicketRoutes()});
    await bootApp(tester, api, location: '/courses/c1/stats/exports', size: const Size(1280, 900));
    await connectLive(tester, api);
    int reads() => api.calls('GET', '/courses/c1/exports').length;
    expect(find.byKey(const ValueKey('export-pending-e1')), findsOneWidget);
    final before = reads();
    await tester.pump(const Duration(seconds: 30));
    expect(reads(), before, reason: 'the 3 second poll is gone');

    jobs = [jobJson('e1')];
    hint(api, 'exports', id: 'e1');
    await tester.pumpAndSettle();
    expect(reads(), before + 1);
    expect(find.textContaining('已完成'), findsOneWidget);
    expect(find.byKey(const ValueKey('export-pending-e1')), findsNothing);

    // Nothing pending any more: no timer, no read.
    await tester.pump(exportSafetyPoll * 2);
    expect(reads(), before + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('exports: a lost hint is made up by the safety read after a minute', (tester) async {
    var jobs = [jobJson('e1', status: 'running')];
    final api = await signedInApi({...exportRoutes(() => jobs), ...liveTicketRoutes()});
    await bootApp(tester, api, location: '/courses/c1/stats/exports', size: const Size(1280, 900));
    await connectLive(tester, api);
    final before = api.calls('GET', '/courses/c1/exports').length;
    jobs = [jobJson('e1')];
    await tester.pump(exportSafetyPoll - const Duration(seconds: 1));
    expect(api.calls('GET', '/courses/c1/exports'), hasLength(before));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/exports'), hasLength(before + 1));
    expect(find.textContaining('已完成'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('meeting times: a change by someone else shows a notice and keeps my unsaved rows; loading the latest drops them', (
    tester,
  ) async {
    var meetings = [meetingJson('m1', 1, 2, 3, location: 'R101')];
    final api = await signedInApi({
      ...courseRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1': (o) async => json({...courseDetail(), 'meetings': meetings, 'periods': periodTable()}),
    });
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(1280, 2400));
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('meetings-stale')), findsNothing);
    // Nothing edited: the new version is simply shown, without a notice.
    meetings = [meetingJson('m1', 1, 2, 3, location: 'R202')];
    hint(api, 'settings');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meetings-stale')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('meeting-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meeting-row-1')), findsOneWidget);
    meetings = [meetingJson('m1', 1, 0, 1, location: 'R303')];
    hint(api, 'settings');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meetings-stale')), findsOneWidget);
    expect(find.byKey(const ValueKey('meeting-row-1')), findsOneWidget, reason: 'my edit is kept');

    await tester.tap(find.byKey(const ValueKey('meetings-stale-reload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meetings-stale')), findsNothing);
    expect(find.byKey(const ValueKey('meeting-row-1')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
