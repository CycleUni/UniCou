import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/network/retry_policy.dart';
import 'package:unicou_app/features/exports/exports_page.dart' show exportMaxPolls, exportSafetyPoll;

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

Map<String, Object?> jobJson(
  String id, {
  String kind = 'grade_summary',
  String format = 'csv',
  String status = 'done',
  String? errorCode,
  int? expiresAt,
}) => {
  'id': id,
  'kind': kind,
  'format': format,
  'params': <String, Object?>{},
  'status': status,
  'file_name': status == 'done' ? '微積分_成績總表_20261122-1000.$format' : null,
  'row_count': status == 'done' ? 31 : null,
  'error_code': errorCode,
  'created_at': _now - 60000,
  'finished_at': status == 'done' ? _now - 30000 : null,
  'expires_at': status == 'done' ? (expiresAt ?? _now + 7 * 86400000) : null,
};

Routes exportRoutes(List<Map<String, Object?>> Function() jobs) => {
  ...courseRoutes(),
  'GET /courses/c1/exports': (o) async => json({'results': jobs(), 'next_cursor': null}),
};

const _large = Size(1280, 900);
const _location = '/courses/c1/stats/exports';

void main() {
  testWidgets('create an xlsx grade summary, wait for the server hint until done, download it', (tester) async {
    var jobs = <Map<String, Object?>>[];
    Map<String, dynamic>? body;
    final file = [0x50, 0x4b, 0x03, 0x04];
    final api = await signedInApi({
      ...exportRoutes(() => jobs),
      ...liveTicketRoutes(),
      'POST /courses/c1/exports': (o) async {
        body = bodyOf(o);
        jobs = [jobJson('e1', format: 'xlsx', status: 'queued')];
        return json(jobs.first, 202);
      },
      'GET /exports/e1/download': (o) async => FakeResponse(200, null, const {}, file),
    });
    await bootApp(tester, api, location: _location, size: _large);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('exports-empty')), findsOneWidget);

    await tester.tap(find.text('Excel（xlsx）'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-create')));
    await tester.pumpAndSettle();
    expect(body, {'kind': 'grade_summary', 'format': 'xlsx'});
    expect(api.calls('POST', '/courses/c1/exports').single.headers['Idempotency-Key'], isNotNull);
    expect(find.text('已建立匯出。完成後將自動下載。'), findsOneWidget);
    expect(find.byKey(const ValueKey('export-pending-e1')), findsOneWidget);
    expect(find.textContaining('排隊中'), findsOneWidget);

    // Nothing polls any more (the old 3 second timer is gone): no read until the server says the job is done.
    final reads = api.calls('GET', '/courses/c1/exports').length;
    jobs = [jobJson('e1', format: 'xlsx', status: 'running')];
    await tester.pump(const Duration(seconds: 30));
    expect(api.calls('GET', '/courses/c1/exports'), hasLength(reads));
    expect(find.textContaining('排隊中'), findsOneWidget);

    jobs = [jobJson('e1', format: 'xlsx')];
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'exports', 'id': 'e1'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/exports'), hasLength(reads + 1));
    expect(find.textContaining('已完成'), findsWidgets);
    expect(find.textContaining('31 列'), findsOneWidget);
    expect(find.textContaining('保留至'), findsOneWidget);
    expect(find.text('匯出已完成，檔案已下載。'), findsOneWidget);

    // Nothing is pending now: no safety timer either.
    await tester.pump(exportSafetyPoll * 3);
    expect(api.calls('GET', '/courses/c1/exports'), hasLength(reads + 1));

    await tester.tap(find.byKey(const ValueKey('download-e1')));
    await tester.pumpAndSettle();
    expect(api.saved, hasLength(2));
    expect(api.saved.last.name, '微積分_成績總表_20261122-1000.xlsx');
    expect(api.saved.last.bytes, file);
    expect(api.saved.last.mime, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    expect(find.text('已下載'), findsOneWidget);
  });

  testWidgets('an export that never finishes: the reads end, a button starts them again', (tester) async {
    // Someone keeps using the page: idle for ten minutes, it would not read at all.
    final allowed = autoRetryAllowed;
    autoRetryAllowed = () => true;
    addTearDown(() => autoRetryAllowed = allowed);
    final api = await signedInApi(exportRoutes(() => [jobJson('e1', status: 'queued')]));
    await bootApp(tester, api, location: _location, size: _large);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 30));
    }
    await tester.pumpAndSettle();
    int reads() => api.calls('GET', '/courses/c1/exports').length;
    expect(reads(), 1 + exportMaxPolls);
    await tester.tap(find.byKey(const ValueKey('updates-retry')));
    await tester.pumpAndSettle();
    expect(reads(), 2 + exportMaxPolls);
    expect(find.byKey(const ValueKey('updates-stopped')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('attendance CSV export sends that kind', (tester) async {
    Map<String, dynamic>? body;
    final api = await signedInApi({
      ...exportRoutes(() => []),
      'POST /courses/c1/exports': (o) async {
        body = bodyOf(o);
        return json(jobJson('e2', kind: 'attendance', status: 'queued'), 202);
      },
    });
    await bootApp(tester, api, location: _location, size: _large);
    await tester.tap(find.text('出缺席'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-create')));
    await tester.pumpAndSettle();
    expect(body, {'kind': 'attendance', 'format': 'csv'});
    expect(find.textContaining('出缺席 · CSV'), findsOneWidget);
  });

  testWidgets('history: failed reason, expired rows have no download', (tester) async {
    final api = await signedInApi(
      exportRoutes(
        () => [
          jobJson('e1', status: 'failed', errorCode: 'common.errInternal'),
          jobJson('e2', expiresAt: _now - 1000),
          jobJson('e3', kind: 'activity_result', status: 'expired'),
          jobJson('e4', kind: 'attendance'),
        ],
      ),
    );
    await bootApp(tester, api, location: _location, size: _large);
    expect(find.text('失敗原因：系統發生錯誤，請稍後再試'), findsOneWidget);
    expect(find.byKey(const ValueKey('download-e1')), findsNothing);
    expect(find.byKey(const ValueKey('download-e2')), findsNothing);
    expect(find.byKey(const ValueKey('download-e3')), findsNothing);
    expect(find.byKey(const ValueKey('download-e4')), findsOneWidget);
    expect(find.textContaining('已過期'), findsNWidgets(2));
    expect(find.textContaining('作答結果'), findsOneWidget);
  });

  testWidgets('a download that expired meanwhile marks the row expired', (tester) async {
    final api = await signedInApi({
      ...exportRoutes(() => [jobJson('e1')]),
      'GET /exports/e1/download': (o) async => FakeResponse.error(410, 'export.errExpired'),
    });
    await bootApp(tester, api, location: _location, size: _large);
    await tester.tap(find.byKey(const ValueKey('download-e1')));
    await tester.pumpAndSettle();
    expect(find.text('匯出檔已過期，請重新匯出'), findsOneWidget);
    expect(find.byKey(const ValueKey('download-e1')), findsNothing);
    expect(api.saved, isEmpty);
  });

  testWidgets('create failure shows the error; a retry reuses the idempotency key', (tester) async {
    var fail = true;
    final api = await signedInApi({
      ...exportRoutes(() => []),
      'POST /courses/c1/exports': (o) async =>
          fail ? FakeResponse.error(500, 'common.errInternal') : json(jobJson('e1', status: 'queued'), 202),
    });
    await bootApp(tester, api, location: _location, size: _large);
    await tester.tap(find.byKey(const ValueKey('export-create')));
    await tester.pumpAndSettle();
    expect(find.textContaining('系統發生錯誤'), findsOneWidget);
    fail = false;
    await tester.tap(find.byKey(const ValueKey('export-create')));
    await tester.pumpAndSettle();
    final posts = api.calls('POST', '/courses/c1/exports');
    expect(posts, hasLength(2));
    expect(posts[0].headers['Idempotency-Key'], posts[1].headers['Idempotency-Key']);
    expect(find.byKey(const ValueKey('export-e1')), findsOneWidget);
  });

  testWidgets('history load error with retry', (tester) async {
    var fail = true;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/exports': (o) async =>
          fail ? FakeResponse.error(500, 'common.errInternal') : json({'results': <Object>[], 'next_cursor': null}),
    });
    await bootApp(tester, api, location: _location, size: _large);
    expect(find.text('系統發生錯誤，請稍後再試'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exports-empty')), findsOneWidget);
  });

  testWidgets('a school format: reorder columns, pick Big5, save it for the course and export with it', (tester) async {
    Map<String, dynamic>? saved;
    Map<String, dynamic>? body;
    final api = await signedInApi({
      ...exportRoutes(() => []),
      'GET /courses/c1/export-layouts/grade_summary': (o) async => json({
        'kind': 'grade_summary',
        'available': [
          {'key': 'student_no', 'title': '學號'},
          {'key': 'name', 'title': '姓名'},
        ],
        'mine': null,
        'course': null,
      }),
      'PUT /courses/c1/export-layouts/grade_summary': (o) async {
        saved = bodyOf(o);
        return json({'kind': 'grade_summary', 'available': <Object>[], 'mine': null, 'course': null});
      },
      'POST /courses/c1/exports': (o) async {
        body = bodyOf(o);
        return json({
          ...jobJson('e1'),
          'params': {
            'unencodable': ['堃'],
          },
        }, 202);
      },
    });
    await bootApp(tester, api, location: _location, size: const Size(1280, 1600));
    await tester.tap(find.byKey(const ValueKey('export-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('layout-down-0')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('layout-encoding')));
    await tester.tap(find.byKey(const ValueKey('layout-encoding')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Big5（舊版校務系統）').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('layout-scope')));
    await tester.tap(find.byKey(const ValueKey('layout-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('整門課的教學團隊').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('layout-save')));
    await tester.pumpAndSettle();
    final layout = {
      'columns': [
        {'key': 'name'},
        {'key': 'student_no'},
      ],
      'encoding': 'big5',
      'header': true,
    };
    expect(saved, {'scope': 'course', 'layout': layout});
    await tester.tap(find.byKey(const ValueKey('layout-export')));
    await tester.pumpAndSettle();
    expect(body, {
      'kind': 'grade_summary',
      'format': 'csv',
      'params': {'layout': layout},
    });
  });
}
