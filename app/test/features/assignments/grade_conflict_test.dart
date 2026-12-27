import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson, past, staffApi, subJson;

const _score = ValueKey('hw-grade-score');
const _feedback = ValueKey('hw-grade-feedback');
const _notice = ValueKey('hw-grade-handed-in-again');

String _typed(WidgetTester tester, Key key) =>
    tester.widget<EditableText>(find.descendant(of: find.byKey(key), matching: find.byType(EditableText))).controller.text;

/// The dialog on a student who hands in again (version 3) while it is open; [down] makes the reload fail.
Future<List<Map<String, dynamic>>> _open(WidgetTester tester, {bool Function()? down, bool versioned = true}) async {
  final grades = <Map<String, dynamic>>[];
  var version = 2;
  var reads = 0;
  Map<String, Object?> row() => {
    ...subJson('u1', 1, fileId: 'f$version'),
    'version': versioned ? version : null,
    'files': [
      {'file_id': 'f$version', 'file_name': 'v$version.pdf', 'size_bytes': 10},
    ],
  };
  final api = await staffApi(
    {
      'GET /assignments/h1/submissions': (o) async {
        if (reads++ > 0 && (down?.call() ?? false)) return FakeResponse.error(503, 'common.errUnavailable');
        // On the second page, as in a large class.
        return o.queryParameters['cursor'] == null && version > 2
            ? json({'results': <Object>[], 'next_cursor': 'more'})
            : json({
                'results': [row()],
                'next_cursor': null,
              });
      },
      'PUT /assignments/h1/submissions/u1/grade': (o) async {
        grades.add(bodyOf(o));
        if (versioned && grades.length == 1) version = 3;
        final sent = bodyOf(o)['version'];
        if (sent != null && sent != version) return FakeResponse.error(409, 'common.errConflict', extra: {'current_version': version});
        return json({'user_id': 'u1', 'score': bodyOf(o)['score'], 'feedback': bodyOf(o)['feedback'], 'graded_at': past});
      },
    },
    list: [hwJson('h1', maxScore: 10)],
  );
  await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: const Size(1280, 900));
  await tester.tap(find.byKey(const ValueKey('sub-grade-u1')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(_score), '8');
  await tester.enterText(find.byKey(_feedback), '很好');
  await tester.pumpAndSettle();
  return grades;
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('hw-grade-save')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('handed in again meanwhile: nothing is saved, the new files show, and saving again grades them', (tester) async {
    final grades = await _open(tester);
    expect(find.textContaining('v2.pdf'), findsWidgets);
    await _save(tester);
    expect(grades.single['version'], 2);
    expect(find.byKey(_notice), findsOneWidget);
    final dialog = find.byType(UDialog);
    expect(find.descendant(of: dialog, matching: find.textContaining('v3.pdf')), findsOneWidget);
    expect(_typed(tester, _score), '8');
    expect(_typed(tester, _feedback), '很好');

    await _save(tester);
    expect(grades.last, {'score': 8, 'feedback': '很好', 'version': 3});
    expect(find.byKey(_score), findsNothing);
  });

  testWidgets('the new files cannot be read: the next save is still for the version that was seen', (tester) async {
    var down = true;
    final grades = await _open(tester, down: () => down);
    await _save(tester);
    expect(find.byKey(_notice), findsOneWidget);
    expect(find.byKey(const ValueKey('hw-grade-files-stale')), findsOneWidget);
    down = false;
    await _save(tester);
    expect([for (final g in grades) g['version']], [2, 2]);
    expect(find.descendant(of: find.byType(UDialog), matching: find.textContaining('v3.pdf')), findsOneWidget);
    await _save(tester);
    expect(grades.last['version'], 3);
    expect(find.byKey(_score), findsNothing);
  });

  testWidgets('a server that lists no version is sent none', (tester) async {
    final grades = await _open(tester, versioned: false);
    await _save(tester);
    expect(grades.single, {'score': 8, 'feedback': '很好'});
  });
}
