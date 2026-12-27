import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/assignments/assignment_links.dart';

import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson, staffApi, studentApi, subJson;

const _doc = 'https://docs.example.edu/d/1?usp=sharing';

void main() {
  test('what counts as a link', () {
    expect(hwLinkOf(' $_doc '), _doc);
    expect(hwLinkOf('site.example.edu/a'), 'https://site.example.edu/a');
    for (final bad in [
      '',
      'my report',
      'report',
      'http://example.edu',
      'javascript:alert(1)',
      'mailto:a@example.edu',
      'https://bank.example@evil.example',
      'https://example.edu/${'a' * 2000}',
    ]) {
      expect(hwLinkOf(bad), isNull, reason: bad);
    }
  });

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('a student hands in a link without a file and opens it again', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final opened = <String>[];
    final api = await studentApi(
      {
        'PUT /assignments/h1/my-submission': (o) async {
          sent.add(bodyOf(o));
          return json({
            'file_id': '',
            'file_ids': <Object>[],
            'links': [_doc],
            'version': 1,
            'replaced': false,
          });
        },
      },
      list: [hwJson('h1', staff: false)],
    );
    await bootApp(
      tester,
      api,
      location: '/courses/c1/assignments/h1',
      extra: [
        openHwLinkProvider.overrideWithValue((link) async {
          opened.add(link);
          return true;
        }),
      ],
    );
    // One button for files and links.
    await tap(tester, 'hw-add');
    expect(find.text('檔案'), findsOneWidget);
    await tester.tap(find.text('連結'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('hw-link-field')), 'http://example.edu');
    await tap(tester, 'hw-link-add');
    expect(find.text('請輸入以 https:// 開頭的完整網址'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('hw-link-field')), _doc.substring('https://'.length));
    await tap(tester, 'hw-link-add');
    expect(find.byKey(const ValueKey('hw-staged-link-$_doc')), findsOneWidget);
    expect(sent, isEmpty);
    await tap(tester, 'hw-submit');
    expect(sent.single, {
      'file_ids': <Object>[],
      'links': [_doc],
    });
    expect(find.byKey(const ValueKey('hw-staged-link-$_doc')), findsNothing);
    expect(find.byKey(const ValueKey('hw-my-download')), findsNothing);
    await tap(tester, 'hw-link-open-$_doc');
    expect(opened, [_doc]);
  });

  testWidgets('staff open a submission of links only from the list and while grading', (tester) async {
    final opened = <String>[];
    final api = await staffApi(
      {
        'GET /assignments/h1/submissions': (o) async => json({
          'results': [
            {
              ...subJson('u1', 1, fileId: ''),
              'file_name': null,
              'size_bytes': null,
              'files': <Object>[],
              'links': [_doc],
            },
          ],
          'next_cursor': null,
        }),
      },
      list: [hwJson('h1', maxScore: 10)],
    );
    await bootApp(
      tester,
      api,
      location: '/courses/c1/assignments/h1',
      size: const Size(1280, 900),
      extra: [
        openHwLinkProvider.overrideWithValue((link) async {
          opened.add(link);
          return true;
        }),
      ],
    );
    expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining(_doc)), findsOneWidget);
    await tap(tester, 'sub-download-u1');
    expect(opened, [_doc]);
    await tap(tester, 'sub-grade-u1');
    expect(find.byKey(const ValueKey('hw-grade-no-files')), findsNothing);
    await tap(tester, 'hw-link-open-$_doc');
    expect(opened, [_doc, _doc]);
  });
}
