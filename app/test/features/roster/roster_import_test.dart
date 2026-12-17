import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/roster/csv_picker.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const csv = 'name,email,student_no\n王小明,s1@example.edu,B1\n,bad-email,B2\n';

Map<String, dynamic> preview() => {
  'import_id': 'imp1',
  'expires_at': 1,
  'summary': {'total': 3, 'new_accounts': 1, 'existing_accounts': 1, 'already_members': 0, 'errors': 1},
  'rows': [
    {'line': 2, 'email': 's1@example.edu', 'name': '王小明', 'student_no': 'B1', 'status': 'new_account'},
    {'line': 3, 'email': 'bad-email', 'name': '', 'student_no': 'B2', 'status': 'error', 'error': 'roster.validation.invalidEmail'},
    {'line': 4, 'email': 's3@example.edu', 'name': '李', 'student_no': null, 'status': 'existing_account'},
  ],
};

void main() {
  testWidgets('upload → preview marks error rows → confirm → counts → back to a reloaded roster', (tester) async {
    var memberLoads = 0;
    String? uploaded;
    String? contentType;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async {
        memberLoads++;
        return json({'results': <Object>[], 'next_cursor': null});
      },
      'POST /courses/c1/roster-imports': (o) async {
        uploaded = o.data as String;
        contentType = o.contentType;
        return json(preview(), 201);
      },
      'POST /roster-imports/imp1/commit': (o) async => json({'created_accounts': 1, 'added': 2, 'pending_invitations': 1}),
    });
    final c = await bootApp(
      tester,
      api,
      location: '/courses/c1/roster',
      size: const Size(1280, 900),
      extra: [csvPickerProvider.overrideWithValue(() async => const PickedCsv('roster.csv', csv))],
    );
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-roster')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-csv')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-csv')));
    await tester.pumpAndSettle();
    expect(uploaded, csv);
    expect(contentType, startsWith('text/csv'));
    expect(find.text('錯誤 1'), findsOneWidget);
    expect(find.text('Email 格式不正確'), findsOneWidget);
    expect(find.text('確認匯入 2 位'), findsOneWidget);

    final before = memberLoads;
    await tester.tap(find.text('確認匯入 2 位'));
    await tester.pumpAndSettle();
    expect(find.text('已加入 2 位學生，其中新建 1 個帳號'), findsOneWidget);
    expect(find.text('其中 1 位尚無帳號，已建立邀請。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'), findsOneWidget);
    await tester.tap(find.text('回到名單'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/roster');
    expect(memberLoads, greaterThan(before));
  });

  testWidgets('a number a student typed in is flagged in the preview and after the import (SDD §22.69)', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'POST /courses/c1/roster-imports': (o) async => json({
        'import_id': 'imp1',
        'expires_at': 1,
        'summary': {'total': 1, 'new_accounts': 1, 'existing_accounts': 0, 'already_members': 0, 'errors': 0, 'claim_conflicts': 1},
        'rows': [
          {
            'line': 2,
            'email': 's1@example.edu',
            'name': '王小明',
            'student_no': 'B1',
            'status': 'new_account',
            'claim_conflict': {'user_id': 'u9', 'display_name': '陳同學'},
          },
        ],
      }, 201),
      'POST /roster-imports/imp1/commit': (o) async => json({'created_accounts': 1, 'added': 1, 'pending_invitations': 0}),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster',
      size: const Size(1280, 900),
      extra: [csvPickerProvider.overrideWithValue(() async => const PickedCsv('roster.csv', csv))],
    );
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-roster')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-csv')));
    await tester.pumpAndSettle();
    expect(find.text('學號衝突 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-conflicts-note')), findsOneWidget);
    expect(find.textContaining('與「陳同學」自填的學號相同'), findsOneWidget);
    await tester.tap(find.text('確認匯入 1 位'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-conflicts-done')), findsOneWidget);
  });

  testWidgets('an empty file is reported by the server and the wizard stays on the first step', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'_': 'roster.validation.csvEmpty'},
        },
      ),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      extra: [csvPickerProvider.overrideWithValue(() async => const PickedCsv('empty.csv', 'name,email\n'))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-csv')));
    await tester.pumpAndSettle();
    expect(find.text('檔案沒有資料列'), findsOneWidget);
    expect(find.byKey(const ValueKey('pick-csv')), findsOneWidget);
  });

  testWidgets('an expired preview cannot be committed and offers choosing again', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json(preview(), 201),
      'POST /roster-imports/imp1/commit': (o) async => FakeResponse.error(409, 'roster.errImportNotPending'),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 900),
      extra: [csvPickerProvider.overrideWithValue(() async => const PickedCsv('roster.csv', csv))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-csv')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認匯入 2 位'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
    await tester.tap(find.text('重新選擇檔案'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-csv')), findsOneWidget);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/roster/import', extra: [csvPickerProvider.overrideWithValue(() async => null)]);
    await tester.tap(find.byKey(const ValueKey('pick-csv')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/roster-imports'), isEmpty);
  });
}
