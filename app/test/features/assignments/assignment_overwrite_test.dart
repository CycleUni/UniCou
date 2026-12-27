import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson;

const _save = ValueKey('hw-save');
const _notice = ValueKey('hw-save-overwrites');

/// The editor on rev 3 while a colleague's save has already made it rev 4; [answers] are the PATCH replies in turn.
Future<List<Object?>> _open(WidgetTester tester, List<FakeResponse> answers) async {
  final revs = <Object?>[];
  var reads = 0;
  final api = await signedInApi({
    ...courseRoutes(),
    'GET /courses/c1/assignments': (o) async => json({
      'results': [hwJson('h1', rev: reads++ == 0 ? 3 : 4)],
      'next_cursor': null,
    }),
    'PATCH /assignments/h1': (o) async {
      revs.add(bodyOf(o)['rev']);
      return answers[revs.length - 1];
    },
  });
  await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
  await tester.enterText(find.byKey(const ValueKey('hw-title')), '作業一（修訂）');
  return revs;
}

Future<void> _press(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(_save));
  await tester.tap(find.byKey(_save));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a failure that is no conflict never turns into an overwrite', (tester) async {
    final unavailable = FakeResponse.error(503, 'common.errUnavailable');
    final revs = await _open(tester, [unavailable, unavailable, json(hwJson('h1'))]);
    await _press(tester);
    expect(find.byKey(_notice), findsNothing);
    await _press(tester);
    await _press(tester);
    expect(revs, [3, 3, 3]);
  });

  testWidgets('after a conflict the page says that saving again overwrites, and only the revision it spoke of', (tester) async {
    final revs = await _open(tester, [
      FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 4}),
      FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 5}),
      json(hwJson('h1')),
    ]);
    await _press(tester);
    expect(find.byKey(_notice), findsOneWidget);
    // A third save meanwhile (rev 5) is refused and said again, not taken along.
    await _press(tester);
    expect(find.byKey(_notice), findsOneWidget);
    await _press(tester);
    expect(revs, [3, 4, 5]);
  });

  testWidgets('a failure after the conflict drops the go-ahead: the next save asks again', (tester) async {
    final conflict = FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 4});
    final revs = await _open(tester, [conflict, FakeResponse.error(503, 'common.errUnavailable'), conflict, json(hwJson('h1'))]);
    for (var i = 0; i < 4; i++) {
      await _press(tester);
    }
    expect(revs, [3, 4, 3, 4]);
  });
}
