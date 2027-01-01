import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/features/roster/convert/roster_converter.dart';
import 'package:unicou_app/features/roster/roster_file_picker.dart';
import 'package:unicou_app/features/roster/roster_page.dart';
import 'package:unicou_app/features/roster/roster_repository.dart';
import 'package:unicou_app/shared/forms/form_card.dart';
import 'package:unicou_app/shared/ui/ui.dart';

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
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async {
        memberLoads++;
        return json({'results': <Object>[], 'next_cursor': null});
      },
      'POST /courses/c1/roster-imports': (o) async {
        uploaded = bodyOf(o)['csv'] as String;
        expect(bodyOf(o), isNot(contains('match')));
        return json(preview(), 201);
      },
      'POST /roster-imports/imp1/commit': (o) async => json({'created_accounts': 1, 'added': 2, 'pending_invitations': 1}),
    });
    final c = await bootApp(
      tester,
      api,
      location: '/courses/c1/roster',
      size: const Size(1280, 900),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('roster.csv', utf8.encode(csv)))],
    );
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-roster')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-roster')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(uploaded, csv);
    expect(find.text('錯誤 1'), findsOneWidget);
    expect(find.text('Email 格式不正確'), findsOneWidget);
    expect(find.text('確認匯入 2 位'), findsOneWidget);

    final before = memberLoads;
    await tester.tap(find.text('確認匯入 2 位'));
    await tester.pumpAndSettle();
    expect(find.text('已加入 2 位學生，其中新建 1 個帳號'), findsOneWidget);
    expect(find.text('其中 1 位尚無帳號，已建立邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'), findsOneWidget);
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
        'summary': {'total': 2, 'new_accounts': 2, 'existing_accounts': 0, 'already_members': 0, 'errors': 0, 'claim_conflicts': 1},
        'rows': [
          {
            'line': 2,
            'email': 's1@example.edu',
            'name': '王小明',
            'student_no': 'B1',
            'status': 'new_account',
            'claim_conflict': {'user_id': 'u9', 'display_name': '陳同學'},
          },
          {'line': 3, 'email': 'b2@example.edu', 'name': '', 'student_no': 'B2', 'status': 'new_account'},
        ],
      }, 201),
      'POST /roster-imports/imp1/commit': (o) async => json({'created_accounts': 1, 'added': 1, 'pending_invitations': 0}),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster',
      size: const Size(1280, 900),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('roster.csv', utf8.encode(csv)))],
    );
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-roster')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.text('學號衝突 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-conflicts-note')), findsOneWidget);
    expect(find.textContaining('與「陳同學」自填的學號相同'), findsOneWidget);
    // A name that is missing is said, on top and in its row.
    expect(find.textContaining('1 位學生沒有姓名'), findsOneWidget);
    expect(find.textContaining('將顯示為「b2」'), findsOneWidget);
    await tester.tap(find.text('確認匯入 2 位'));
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
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('empty.csv', utf8.encode('name,email\n')))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.text('檔案沒有資料列'), findsOneWidget);
    expect(find.byKey(const ValueKey('pick-roster')), findsOneWidget);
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
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('roster.csv', utf8.encode(csv)))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認匯入 2 位'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
    await tester.tap(find.text('重新選擇檔案'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-roster')), findsOneWidget);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      extra: [rosterFilePickerProvider.overrideWithValue(() async => null)],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/roster-imports'), isEmpty);
  });

  Map<String, dynamic> comparison() => {
    'import_id': 'imp1',
    'expires_at': 1,
    'mode': 'match',
    'source': 'chihlee',
    'summary': {'mode': 'match', 'total': 7, 'matched': 1, 'confirm': 1, 'name_differs': 2, 'conflicts': 1, 'not_joined': 1, 'errors': 1},
    'groups': <Object>[],
    'rows': [
      {
        'line': 2,
        'student_no': 'B1',
        'name': '王小明',
        'status': 'confirm',
        'user_id': 'u1',
        'display_name': '王 小明',
        'email': 'a@example.com',
      },
      {
        'line': 3,
        'student_no': 'B2',
        'name': '李〓',
        'status': 'name_differs',
        'user_id': 'u2',
        'display_name': 'Mary',
        'name_unclear': true,
      },
      {'line': 4, 'student_no': 'B3', 'name': '陳大文', 'status': 'name_differs', 'user_id': 'u3', 'display_name': 'Ken'},
      {'line': 5, 'student_no': 'B4', 'name': '林同學', 'status': 'matched', 'user_id': 'u4', 'display_name': '林同學'},
      {'line': 6, 'student_no': 'B5', 'name': '張同學', 'status': 'conflict'},
      {'line': 7, 'student_no': 'B6', 'name': '黃同學', 'status': 'not_joined'},
      {'line': 8, 'student_no': 'B1', 'name': '王小明', 'status': 'error', 'error': 'roster.validation.duplicateStudentNo'},
    ],
    'missing': [
      {'user_id': 'u9', 'display_name': '周同學', 'student_no': 'X9', 'email': 'x@example.com'},
    ],
  };

  Future<void> openComparison(WidgetTester tester, FakeApi api) async {
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 2000),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('名單.csv', utf8.encode(csv)))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
  }

  bool checked(WidgetTester tester, int line) =>
      tester.widget<UCheckRow>(find.descendant(of: find.byKey(ValueKey('match-row-$line')), matching: find.byType(UCheckRow))).value;

  testWidgets('a list of student numbers: agreeing names start selected, others are for staff, and only the chosen are sent (SDD §22.88)', (
    tester,
  ) async {
    Object? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json(comparison(), 201),
      'POST /roster-imports/imp1/confirm-numbers': (o) async {
        sent = bodyOf(o);
        return json({'confirmed': 1, 'grouped': 0, 'changed': 1});
      },
    });
    await openComparison(tester, api);
    expect(find.byKey(const ValueKey('match-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('import-not-yet')), findsNothing);
    expect(checked(tester, 2), isTrue);
    expect(checked(tester, 3), isFalse);
    expect(checked(tester, 4), isFalse);
    expect(find.byType(UCheckRow), findsNWidgets(4), reason: 'three members and select all; nothing else can be ticked');
    expect(find.textContaining('帳號顯示為「Mary」'), findsOneWidget);
    expect(find.text('學號重複'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-unclear-names')), findsOneWidget);
    expect(find.text('1 位現有學生不在這份名單中'), findsOneWidget);
    expect(find.text('確認 1 位的學號'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('match-select-differs')));
    await tester.pumpAndSettle();
    expect(find.text('確認 3 位的學號'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('match-row-4')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認 2 位的學號'));
    await tester.pumpAndSettle();
    expect(((sent! as Map)['user_ids'] as List).toSet(), {'u1', 'u2'});
    expect(find.text('已確認 1 位學生的學號'), findsOneWidget);
    expect(find.byKey(const ValueKey('match-changed')), findsOneWidget);
    expect(api.calls('POST', '/roster-imports/imp1/commit'), isEmpty);
  });

  testWidgets('with nobody to confirm the button is off, unless the file has groups to apply', (tester) async {
    Object? sent;
    var groups = <Object>[];
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json({
        ...comparison(),
        'groups': groups,
        'rows': [
          {'line': 5, 'student_no': 'B4', 'name': '林同學', 'status': 'matched', 'user_id': 'u4', 'display_name': '林同學', 'group': 'A'},
        ],
      }, 201),
      'POST /roster-imports/imp1/confirm-numbers': (o) async {
        sent = bodyOf(o);
        return json({'confirmed': 0, 'grouped': 1, 'changed': 0});
      },
    });
    await openComparison(tester, api);
    await tester.tap(find.text('確認 0 位的學號'));
    await tester.pumpAndSettle();
    expect(sent, isNull);
    await tester.tap(find.text('重新選擇檔案'));
    await tester.pumpAndSettle();
    groups = [
      {'name': 'A', 'rows': 1, 'exists': false},
    ];
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('套用組別'));
    await tester.pumpAndSettle();
    expect(sent, {'user_ids': <String>[]});
    expect(find.byKey(const ValueKey('import-grouped')), findsOneWidget);
  });

  testWidgets('a list imported before anyone joined can be kept: valid rows only, and leaving asks nothing (SDD §22.89)', (tester) async {
    Object? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json({
        ...comparison(),
        'rows': [
          {'line': 2, 'student_no': 'B1', 'name': '王小明', 'group': 'A', 'status': 'not_joined'},
          {'line': 3, 'student_no': 'B2', 'name': '', 'status': 'not_joined'},
          {'line': 4, 'student_no': null, 'name': '丙', 'status': 'error', 'error': 'roster.validation.studentNoInvalid'},
        ],
      }, 201),
      'PUT /courses/c1/roster-list': (o) async {
        sent = bodyOf(o);
        return const FakeResponse(204);
      },
    });
    await openComparison(tester, api);
    expect(find.textContaining('210 天'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('keep-roster')));
    await tester.pumpAndSettle();
    expect(sent, {
      'rows': [
        {'student_no': 'B1', 'name': '王小明', 'group': 'A'},
        {'student_no': 'B2', 'name': '', 'group': null},
      ],
    });
    expect(find.byKey(const ValueKey('keep-roster')), findsNothing);
    expect(find.textContaining('已保留這份名單'), findsOneWidget);
    await tester.tap(find.byType(UBackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('keep-roster-card')), findsNothing);
  });

  testWidgets('the kept list: compared without a file, then deleted after asking', (tester) async {
    Object? sent;
    var saved = true;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/roster-list': (o) async =>
          json(saved ? {'saved': true, 'rows': 60, 'saved_at': 1790000000000, 'to_confirm': 2} : {'saved': false}),
      'DELETE /courses/c1/roster-list': (o) async {
        saved = false;
        return const FakeResponse(204);
      },
      'POST /courses/c1/roster-imports': (o) async {
        sent = bodyOf(o);
        return json(comparison(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 2000));
    expect(find.textContaining('60 位學生'), findsOneWidget);
    expect(find.text('2 位已加入的學生在保留的名單上，可以確認學號'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('compare-saved')));
    await tester.pumpAndSettle();
    expect(sent, {'saved': true});
    expect(find.text('確認 1 位的學號'), findsOneWidget);
    expect(find.byKey(const ValueKey('keep-roster')), findsNothing, reason: 'it is kept already');

    await tester.tap(find.text('重新選擇檔案'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('delete-saved')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/roster-list'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/roster-list'), hasLength(1));
    expect(find.byKey(const ValueKey('saved-roster')), findsNothing);
  });

  testWidgets('the roster says when members who joined are on the kept list', (tester) async {
    var n = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/members': (o) async => json({
        'results': [
          {
            'user_id': 'u1',
            'display_name': '王小明',
            'email': 'a@example.com',
            'course_role': 'student',
            'seat_no': 1,
            'student_no': 'B1',
            'activated': true,
          },
        ],
        'next_cursor': null,
      }),
      'GET /courses/c1/roster-list': (o) async => json({'saved': true, 'rows': 60, 'saved_at': 1790000000000, 'to_confirm': n}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 2000));
    expect(find.byKey(const ValueKey('saved-roster-notice')), findsNothing);
    n = 3;
    ProviderScope.containerOf(tester.element(find.byType(RosterPage))).invalidate(savedRosterProvider('c1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saved-roster-notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('saved-roster-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saved-roster')), findsOneWidget);
  });

  testWidgets('on the web the file is converted first: only the rows are sent, and a refusal needs no request (SDD §22.87)', (
    tester,
  ) async {
    Object? sent;
    var converted = '{"error":"roster.validation.fileNoStudents"}';
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async {
        sent = bodyOf(o);
        return json(comparison(), 201);
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 2000),
      extra: [
        rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('a.xls', Uint8List(4))),
        rosterConverterProvider.overrideWithValue((_) async => converted),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.text('這個檔案沒有學生資料，請改匯出點名表'), findsOneWidget);
    expect(sent, isNull);
    converted = '{"source":"chihlee","rows":[{"line":1,"name":"王小明","student_no":"B1","account":"","group":null}]}';
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(sent, {
      'source': 'chihlee',
      'rows': [
        {'line': 1, 'name': '王小明', 'student_no': 'B1', 'account': '', 'group': null},
      ],
    });
    expect(find.byKey(const ValueKey('match-banner')), findsOneWidget);
  });

  testWidgets('without the converter (the native apps) only UTF-8 csv is taken, and the page points to the web App', (tester) async {
    final api = await signedInApi(courseRoutes());
    final c = await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 2000),
      extra: [
        rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('big5.csv', Uint8List.fromList([0xbe, 0xc7, 0xb8, 0xb9]))),
      ],
    );
    expect(c.read(rosterFileExtensionsProvider), {'csv', 'txt'});
    expect(find.textContaining('請用瀏覽器開啟網頁版'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('file-error')), findsOneWidget);
    expect(api.calls('POST', '/courses/c1/roster-imports'), isEmpty);
  });

  testWidgets('why a file was refused is shown on the page', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'csv': 'roster.validation.fileMissingColumns'},
        },
      ),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 900),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('a.xls', Uint8List(4)))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.textContaining('找不到學號或 Email 欄位'), findsOneWidget);
  });

  testWidgets('template buttons download full and numbers templates as Excel and CSV', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/roster-imports/template': (o) async => FakeResponse(200, null, const {}, 'tpl-bytes'.codeUnits),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 2000));
    expect(find.byKey(const ValueKey('import-sample')), findsOneWidget);
    expect(find.textContaining('student_no,name,email,group'), findsOneWidget);
    expect(find.textContaining('student_no\nB11200001\n011200002'), findsOneWidget);
    expect(find.byKey(const ValueKey('roster-templates')), findsOneWidget);
    expect(find.byKey(const ValueKey('roster-templates-note')), findsOneWidget);

    for (final (key, kind, format, name, mime) in const [
      (
        'roster-template-full-xlsx',
        'full',
        'xlsx',
        'roster-import-template.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
      ('roster-template-full-csv', 'full', 'csv', 'roster-import-template.csv', 'text/csv'),
      (
        'roster-template-numbers-xlsx',
        'numbers',
        'xlsx',
        'roster-numbers-template.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
      ('roster-template-numbers-csv', 'numbers', 'csv', 'roster-numbers-template.csv', 'text/csv'),
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      final call = api.calls('GET', '/courses/c1/roster-imports/template').last;
      expect(call.queryParameters, {'format': format, 'kind': kind, 'lang': 'zh'});
      expect(api.saved.last.name, name);
      expect(api.saved.last.mime, mime);
    }
  });

  testWidgets('a template comes from the site\'s static file, without asking the API', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET http://api.test/templates/roster-numbers-template.csv': (o) async => FakeResponse(200, null, const {}, 'static-bytes'.codeUnits),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 2000));
    await tester.tap(find.byKey(const ValueKey('roster-template-numbers-csv')));
    await tester.pumpAndSettle();
    expect(api.saved.single.name, 'roster-numbers-template.csv');
    expect(api.calls('GET', '/courses/c1/roster-imports/template'), isEmpty);
  });

  testWidgets('a no-name row in comparison shows the verify note, is not preselected, and can be confirmed once ticked', (tester) async {
    Object? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json({
        'import_id': 'imp1',
        'expires_at': 1,
        'mode': 'match',
        'source': 'table',
        'summary': {
          'mode': 'match',
          'total': 2,
          'matched': 0,
          'confirm': 0,
          'name_differs': 0,
          'no_name': 1,
          'conflicts': 0,
          'not_joined': 1,
          'errors': 0,
        },
        'groups': <Object>[],
        'rows': [
          {
            'line': 2,
            'student_no': '011200002',
            'name': '',
            'status': 'name_differs',
            'no_name': true,
            'user_id': 'u1',
            'display_name': '王小明',
            'email': 'ming@example.edu',
          },
          {'line': 3, 'student_no': 'B11200001', 'name': '', 'status': 'not_joined'},
        ],
        'missing': <Object>[],
      }, 201),
      'POST /roster-imports/imp1/confirm-numbers': (o) async {
        sent = bodyOf(o);
        return json({'confirmed': 1, 'grouped': 0, 'changed': 0});
      },
    });
    await openComparison(tester, api);
    expect(find.byKey(const ValueKey('match-total-no-name')), findsOneWidget);
    expect(find.textContaining('名單沒有姓名，請核對'), findsOneWidget);
    expect(find.textContaining('王小明'), findsOneWidget);
    expect(checked(tester, 2), isFalse);
    expect(find.text('確認 0 位的學號'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('match-row-2')));
    await tester.pumpAndSettle();
    expect(checked(tester, 2), isTrue);
    await tester.tap(find.text('確認 1 位的學號'));
    await tester.pumpAndSettle();
    expect(sent, {
      'user_ids': ['u1'],
    });
    expect(find.text('已確認 1 位學生的學號'), findsOneWidget);
  });

  testWidgets('new group tag in roster import preview uses plus icon instead of sparkles', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => json({
        ...preview(),
        'groups': [
          {'name': 'A組', 'rows': 2, 'exists': false},
        ],
      }, 201),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 900),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('roster.csv', utf8.encode(csv)))],
    );
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(find.textContaining('A組'), findsOneWidget);
    expect(find.byIcon(AppIcons.plus), findsOneWidget);
    expect(find.byIcon(AppIcons.sparkles), findsNothing);
  });

  group('correcting a name that could not be read (SDD §22.87)', () {
    String converted(List<Map<String, dynamic>> rows) => jsonEncode({'source': 'table', 'rows': rows});
    Map<String, dynamic> fileRow(int line, String name, String no, {String account = ''}) => {
      'line': line,
      'name': name,
      'student_no': no,
      'account': account,
      'group': null,
    };

    /// As the API answers for [rows]: by e-mail when any row has one, else a comparison where u<line> holds the number
    /// and `names[line]` is on that account.
    Map<String, dynamic> answer(List<dynamic> rows, {Map<int, String> names = const {}, String id = 'imp1'}) {
      final byEmail = rows.any((r) => ((r as Map)['account'] as String? ?? '').contains('@'));
      final out = [
        for (final r in rows.cast<Map<dynamic, dynamic>>())
          {
            'line': r['line'],
            'name': r['name'],
            'student_no': r['student_no'],
            'email': byEmail ? r['account'] : 'u${r['line']}@example.edu',
            if ((r['name'] as String).contains('〓')) 'name_unclear': true,
            if (byEmail) 'status': 'new_account',
            if (!byEmail) ...{
              'status': names[r['line']] == r['name'] ? 'confirm' : 'name_differs',
              'user_id': 'u${r['line']}',
              'display_name': names[r['line']],
            },
          },
      ];
      return {
        'import_id': id,
        'expires_at': 1,
        if (!byEmail) 'mode': 'match',
        'summary': {
          'total': out.length,
          if (byEmail) 'new_accounts': out.length,
          if (!byEmail) 'confirm': out.where((r) => r['status'] == 'confirm').length,
          if (!byEmail) 'name_differs': out.where((r) => r['status'] == 'name_differs').length,
        },
        'rows': out,
      };
    }

    Future<void> open(WidgetTester tester, FakeApi api, String file, {Size size = const Size(1280, 2000)}) async {
      await bootApp(
        tester,
        api,
        location: '/courses/c1/roster/import',
        size: size,
        extra: [
          rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('名單.xls', Uint8List(4))),
          rosterConverterProvider.overrideWithValue((_) async => file),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('pick-roster')));
      await tester.pumpAndSettle();
    }

    Finder edit(int line) => find.byKey(ValueKey('edit-name-$line'));

    Future<void> rename(WidgetTester tester, int line, String name) async {
      await tester.tap(edit(line));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('name-field')), name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    List<String> sentNames(Object? body) => [for (final r in (body! as Map)['rows'] as List) (r as Map)['name'] as String];

    testWidgets('e-mail preview: the rows are sent again with the new name, and edits add up', (tester) async {
      final sent = <Object?>[];
      var ids = 0;
      String? committed;
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async {
          sent.add(bodyOf(o));
          return json(answer(bodyOf(o)['rows'] as List, id: 'imp${++ids}'), 201);
        },
        'POST /roster-imports/imp4/commit': (o) async {
          committed = 'imp4';
          return json({'created_accounts': 2, 'added': 2, 'pending_invitations': 0});
        },
      });
      await open(
        tester,
        api,
        converted([fileRow(2, '李〓', 'B1', account: 'a@example.edu'), fileRow(3, '王〓明', 'B2', account: 'b@example.edu')]),
      );
      expect(find.textContaining('2 位的姓名含有無法辨識的字'), findsOneWidget);
      expect(find.textContaining('重新匯入'), findsNothing, reason: 'it can be corrected here');

      await tester.tap(edit(2));
      await tester.pumpAndSettle();
      expect(tester.widget<UTextField>(find.byKey(const ValueKey('name-field'))).controller!.text, '李〓');
      await tester.enterText(find.byKey(const ValueKey('name-field')), '  李堃  ');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('name-save')));
      await tester.pumpAndSettle();
      expect(sentNames(sent.last), ['李堃', '王〓明']);
      expect((sent.last! as Map)['source'], 'table');
      expect(find.textContaining('李堃 · a@example.edu'), findsOneWidget);
      expect(find.textContaining('1 位的姓名含有無法辨識的字'), findsOneWidget);

      await rename(tester, 3, '王喆明');
      expect(sentNames(sent.last), ['李堃', '王喆明']);
      expect(find.byKey(const ValueKey('import-unclear-names')), findsNothing);
      expect(find.text('姓名含有無法辨識的字'), findsNothing);

      // A slip in the correction needs no second import either.
      await rename(tester, 2, '李坤');
      expect(sentNames(sent.last), ['李坤', '王喆明']);
      await tester.tap(find.byKey(const ValueKey('commit-import')));
      await tester.pumpAndSettle();
      expect(committed, 'imp4');
    });

    testWidgets('comparison: ticks set by hand stay, a row whose status changed takes the default', (tester) async {
      const names = {2: '李堃', 3: 'Mary', 4: '陳大文', 5: '林同學'};
      Object? confirmed;
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async => json(answer(bodyOf(o)['rows'] as List, names: names), 201),
        'POST /roster-imports/imp1/confirm-numbers': (o) async {
          confirmed = bodyOf(o);
          return json({'confirmed': 3, 'grouped': 0, 'changed': 0});
        },
      });
      await open(
        tester,
        api,
        converted([fileRow(2, '李〓', 'B1'), fileRow(3, 'Ma〓', 'B2'), fileRow(4, '陳大文', 'B3'), fileRow(5, '林同學', 'B4')]),
      );
      expect(
        [
          for (final l in const [2, 3, 4, 5]) checked(tester, l),
        ],
        [false, false, true, true],
      );
      await tester.tap(find.byKey(const ValueKey('match-row-3')));
      await tester.tap(find.byKey(const ValueKey('match-row-4')));
      await tester.pumpAndSettle();

      // The button sits in the row and leaves its tick alone.
      await tester.tap(edit(3));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(checked(tester, 3), isTrue);
      expect(api.calls('POST', '/courses/c1/roster-imports'), hasLength(1));

      await rename(tester, 2, '李堃');
      expect(
        [
          for (final l in const [2, 3, 4, 5]) checked(tester, l),
        ],
        [true, true, false, true],
      );
      expect(edit(5), findsNothing);
      expect(find.text('確認 3 位的學號'), findsOneWidget);
      await tester.tap(find.text('確認 3 位的學號'));
      await tester.pumpAndSettle();
      expect(((confirmed! as Map)['user_ids'] as List).toSet(), {'u2', 'u3', 'u5'});
    });

    testWidgets('while the new preview loads nothing can be confirmed; a failed one keeps the old preview', (tester) async {
      final second = Completer<FakeResponse>();
      var n = 0;
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async =>
            n++ == 0 ? json(answer(bodyOf(o)['rows'] as List, names: const {2: '李堃', 3: 'Ken'}), 201) : second.future,
      });
      await open(tester, api, converted([fileRow(2, '李〓', 'B1'), fileRow(3, '王〓', 'B2')]));
      await tester.tap(find.byKey(const ValueKey('match-row-3')));
      await tester.pumpAndSettle();
      await tester.tap(edit(2));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('name-field')), '李堃');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<SubmitButton>(find.byKey(const ValueKey('confirm-numbers'))).busy, isTrue);
      expect(tester.widget<UIconButton>(edit(3)).onPressed, isNull);
      expect(tester.widget<UButton>(find.byKey(const ValueKey('keep-roster'))).onPressed, isNull);

      second.complete(FakeResponse.error(500, 'common.errInternal'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
      expect(find.textContaining('李〓'), findsOneWidget);
      expect(find.textContaining('李堃 ·'), findsNothing);
      expect(edit(2), findsOneWidget);
      expect(checked(tester, 3), isTrue);
    });

    testWidgets('a refused name is said under the list', (tester) async {
      var n = 0;
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async => n++ == 0
            ? json(answer(bodyOf(o)['rows'] as List), 201)
            : FakeResponse.error(
                400,
                'common.errValidation',
                extra: {
                  'fields': {'csv': 'roster.validation.csvEmpty'},
                },
              ),
      });
      await open(tester, api, converted([fileRow(2, '李〓', 'B1', account: 'a@example.edu')]));
      await rename(tester, 2, '李堃');
      expect(find.text('檔案沒有資料列'), findsOneWidget);
      expect(edit(2), findsOneWidget);
    });

    testWidgets('a kept list holds the old name, so keeping is offered again', (tester) async {
      final kept = <Object?>[];
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async => json(answer(bodyOf(o)['rows'] as List), 201),
        'PUT /courses/c1/roster-list': (o) async {
          kept.add(bodyOf(o));
          return const FakeResponse(204);
        },
      });
      await open(tester, api, converted([fileRow(2, '李〓', 'B1')]));
      await tester.tap(find.byKey(const ValueKey('keep-roster')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('keep-roster')), findsNothing);
      await rename(tester, 2, '李堃');
      await tester.tap(find.byKey(const ValueKey('keep-roster')));
      await tester.pumpAndSettle();
      expect(sentNames(kept.last), ['李堃']);
    });

    testWidgets('an empty or too long name cannot be saved', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /courses/c1/roster-imports': (o) async => json(answer(bodyOf(o)['rows'] as List), 201),
      });
      await open(tester, api, converted([fileRow(2, '〓' * 51, 'B1', account: 'a@example.edu')]));
      await tester.tap(edit(2));
      await tester.pumpAndSettle();
      UButton save() => tester.widget<UButton>(find.byKey(const ValueKey('name-save')));
      expect(save().onPressed, isNull);
      expect(find.text('姓名過長'), findsOneWidget);
      for (final bad in const ['', '   ']) {
        await tester.enterText(find.byKey(const ValueKey('name-field')), bad);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(save().onPressed, isNull);
        expect(find.byKey(const ValueKey('name-field')), findsOneWidget);
      }
      expect(api.calls('POST', '/courses/c1/roster-imports'), hasLength(1));
    });

    testWidgets('no edit action where the App holds no rows: csv text, pasted and kept lists', (tester) async {
      final unclear = answer([fileRow(2, '李〓', 'B1')]);
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /courses/c1/roster-list': (o) async => json({'saved': true, 'rows': 1, 'saved_at': 1790000000000, 'to_confirm': 0}),
        'POST /courses/c1/roster-imports': (o) async => json(unclear, 201),
      });
      await bootApp(
        tester,
        api,
        location: '/courses/c1/roster/import',
        size: const Size(1280, 2000),
        extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('roster.csv', utf8.encode(csv)))],
      );
      Future<void> check() async {
        await tester.pumpAndSettle();
        expect(find.textContaining('重新匯入'), findsOneWidget);
        expect(edit(2), findsNothing);
        await tester.tap(find.text('重新選擇檔案'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const ValueKey('pick-roster')));
      await check();
      await tester.tap(find.byKey(const ValueKey('compare-saved')));
      await check();
      await tester.tap(find.byIcon(AppIcons.clipboardPaste));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('paste-roster')), 'B1\t李〓');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('preview-paste')));
      await check();
    });

    for (final byEmail in const [true, false]) {
      testWidgets('the ${byEmail ? 'e-mail preview' : 'comparison'} fits a narrow screen with large text; keyboard opens the dialog', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final api = await signedInApi({
          ...courseRoutes(),
          'POST /courses/c1/roster-imports': (o) async => json(answer(bodyOf(o)['rows'] as List), 201),
        });
        await open(
          tester,
          api,
          converted([fileRow(2, '${'歐陽' * 20}〓', 'B11200001', account: byEmail ? 'a-rather-long-address@students.example.edu' : '')]),
          size: const Size(360, 2400),
        );
        expect(tester.takeException(), isNull);
        final icon = find.descendant(of: edit(2), matching: find.byType(Icon));
        await tester.ensureVisible(edit(2));
        Focus.of(tester.element(icon)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('name-field')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
