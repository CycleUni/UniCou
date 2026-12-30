import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/grades/gradebook_repository.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const _location = '/courses/c1/stats/gradebook';
const _large = Size(1280, 1600);

void main() {
  testWidgets('pick a file, map the columns, read the report, then download', (tester) async {
    Map<String, dynamic>? preflight;
    Map<String, dynamic>? fill;
    var stale = false;
    final file = [0x50, 0x4b, 0x03, 0x04];
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/gradebook/inspect': (o) async => json({
        'sheets': ['成績'],
        'sheet': '成績',
        'columns': ['A', 'B', 'C'],
        'rows': [
          ['學號', '姓名', '學期成績'],
          ['B1', '學生1', ''],
        ],
        'row_count': 2,
        'header_row': 1,
        'id_column': 'A',
      }),
      'GET /courses/c1/gradebook/sources': (o) async => json({
        'sources': [
          {'key': 'total', 'kind': 'total', 'title': ''},
        ],
      }),
      'POST /courses/c1/gradebook/preflight': (o) async {
        preflight = bodyOf(o);
        return json({
          'sheet': '成績',
          'students_in_file': 1,
          'changes': [
            {'row': 2, 'column': 'C', 'student_no': 'B1', 'name': '學生1', 'before': '', 'after': 88},
          ],
          'issues': [
            {
              'type': 'not_submitted',
              'row': 2,
              'column': null,
              'student_no': 'B1',
              'name': '學生1',
              'items': ['作業一'],
              'value': null,
            },
          ],
          'digest': 'a' * 64,
        });
      },
      'POST /courses/c1/gradebook/fill': (o) async {
        fill = bodyOf(o);
        return stale ? FakeResponse.error(409, 'grades.errReportStale') : FakeResponse(200, null, const {}, file);
      },
    });
    await bootApp(
      tester,
      api,
      location: _location,
      size: _large,
      extra: [gradebookPickerProvider.overrideWithValue(() async => PickedGradebook('計分簿.xlsx', Uint8List.fromList(file)))],
    );

    await tester.tap(find.byKey(const ValueKey('gb-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gb-column-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C（學期成績）').last);
    await tester.pumpAndSettle();
    // Nothing can be downloaded before the report.
    expect(find.byKey(const ValueKey('gb-download')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gb-check')));
    await tester.pumpAndSettle();
    expect(preflight?['mapping'], {
      'sheet': '成績',
      'header_row': 1,
      'id_column': 'A',
      'fills': [
        {'column': 'C', 'source': 'total'},
      ],
    });
    expect(find.byKey(const ValueKey('gb-issue-not_submitted')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('gb-download')));
    await tester.pumpAndSettle();
    expect(fill?['digest'], 'a' * 64);
    expect(api.saved.single.name, '計分簿.xlsx');
    expect(api.saved.single.bytes, file);

    // Grades changed since the report: say so, and require a new report before another download.
    stale = true;
    await tester.tap(find.byKey(const ValueKey('gb-download')));
    await tester.pumpAndSettle();
    expect(find.textContaining('請重新產生預檢報告'), findsOneWidget);
    expect(find.byKey(const ValueKey('gb-download')), findsNothing);
    expect(api.saved, hasLength(1));
  });

  testWidgets('a student number conflict is named and explained; a type this version does not know is still listed', (tester) async {
    Map<String, dynamic> issue(String type, int row) => {
      'type': type,
      'row': row,
      'column': null,
      'student_no': 'B$row',
      'name': null,
      'items': <Object>[],
      'value': null,
    };
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses/c1/gradebook/inspect': (o) async => json({
        'sheets': ['成績'],
        'sheet': '成績',
        'columns': ['A', 'B', 'C'],
        'rows': [
          ['學號', '姓名', '學期成績'],
        ],
        'row_count': 3,
        'header_row': 1,
        'id_column': 'A',
      }),
      'GET /courses/c1/gradebook/sources': (o) async => json({
        'sources': [
          {'key': 'total', 'kind': 'total', 'title': ''},
        ],
      }),
      'POST /courses/c1/gradebook/preflight': (o) async => json({
        'sheet': '成績',
        'students_in_file': 2,
        'changes': <Object>[],
        'issues': [issue('student_no_conflict', 2), issue('something_new', 3)],
        'digest': 'a' * 64,
      }),
    });
    await bootApp(
      tester,
      api,
      location: _location,
      size: _large,
      extra: [
        gradebookPickerProvider.overrideWithValue(() async => PickedGradebook('計分簿.xlsx', Uint8List.fromList([1]))),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('gb-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gb-column-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C（學期成績）').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gb-check')));
    await tester.pumpAndSettle();
    expect(find.text('學號衝突（1）'), findsOneWidget);
    expect(find.text('其他項目（1）'), findsOneWidget);
    await tester.tap(find.text('學號衝突（1）'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gb-conflict-help')), findsOneWidget);
    expect(find.text('B2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
