import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/roster/roster_file_picker.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const pasted = 'B1\t王小明\t第 01 組\nB2\t李小華\t第 01 組\nB3\t陳大文';

Map<String, dynamic> groupedPreview() => {
  'import_id': 'imp2',
  'expires_at': 1,
  'summary': {'total': 3, 'new_accounts': 3, 'existing_accounts': 0, 'already_members': 0, 'errors': 0},
  'groups': [
    {'name': '第 01 組', 'rows': 2, 'exists': false},
    {'name': '報告組', 'rows': 1, 'exists': true},
  ],
  'rows': [
    {'line': 1, 'email': 'b1@school.edu.tw', 'name': '王小明', 'student_no': 'B1', 'group': '第 01 組', 'status': 'new_account'},
    {'line': 2, 'email': 'b2@school.edu.tw', 'name': '李小華', 'student_no': 'B2', 'group': '第 01 組', 'status': 'new_account'},
    {'line': 3, 'email': 'b3@school.edu.tw', 'name': '陳大文', 'student_no': 'B3', 'group': null, 'status': 'new_account'},
  ],
};

void main() {
  testWidgets('paste rows with a domain → preview with groups → commit reports the grouped count', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async {
        sent = bodyOf(o);
        return json(groupedPreview(), 201);
      },
      'POST /roster-imports/imp2/commit': (o) async => json({'created_accounts': 3, 'added': 3, 'pending_invitations': 3, 'grouped': 2}),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 900));
    await tester.tap(find.text('貼上名單'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-roster')), findsNothing);
    final preview = find.descendant(of: find.byKey(const ValueKey('preview-paste')), matching: find.byType(UButton));
    expect(tester.widget<UButton>(preview).onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('email-domain')), 'school.edu.tw');
    await tester.enterText(find.byKey(const ValueKey('paste-roster')), pasted);
    await tester.pump();
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(sent, {'paste': pasted, 'email_domain': 'school.edu.tw'});

    expect(find.text('第 01 組（2 人） · 新組別'), findsOneWidget);
    expect(find.text('報告組（1 人）'), findsOneWidget);
    expect(find.text('B1 · 第 01 組'), findsOneWidget);
    expect(find.text('B3'), findsOneWidget);

    await tester.tap(find.text('確認匯入 3 位'));
    await tester.pumpAndSettle();
    expect(find.text('已將 2 位學生分組'), findsOneWidget);
  });

  testWidgets('student numbers without a domain: the server asks for one next to the domain field', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'email_domain': 'roster.validation.emailDomainRequired'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/roster/import', size: const Size(1280, 900));
    await tester.tap(find.text('貼上名單'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('paste-roster')), 'B1\t王小明');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('preview-paste')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.descendant(of: find.byKey(const ValueKey('email-domain')), matching: find.byType(TextField)),
    );
    expect(field.decoration!.errorText, isNotNull);
    expect(find.byKey(const ValueKey('paste-roster')), findsOneWidget);
  });

  testWidgets('a CSV file sends the domain as a query parameter', (tester) async {
    RequestOptions? req;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/roster-imports': (o) async {
        req = o;
        return json(groupedPreview(), 201);
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/roster/import',
      size: const Size(1280, 900),
      extra: [rosterFilePickerProvider.overrideWithValue(() async => PickedRoster('r.csv', utf8.encode('學號,姓名,組別\nB1,王小明,第 01 組\n')))],
    );
    await tester.enterText(find.byKey(const ValueKey('email-domain')), '@school.edu.tw');
    await tester.tap(find.byKey(const ValueKey('pick-roster')));
    await tester.pumpAndSettle();
    expect(req!.queryParameters['email_domain'], '@school.edu.tw');
    expect(req!.contentType, 'application/octet-stream');
    expect(find.byKey(const ValueKey('import-groups')), findsOneWidget);
  });
}
