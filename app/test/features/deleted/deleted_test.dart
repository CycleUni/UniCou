import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> rowJson(String kind, String id, {String title = '作業一', String? parent, String? by = '王老師'}) => {
  'kind': kind,
  'id': id,
  'parent_id': parent,
  'title': title,
  'deleted_at': DateTime.now().millisecondsSinceEpoch - Duration.millisecondsPerDay,
  'expires_at': DateTime.now().millisecondsSinceEpoch + 29 * Duration.millisecondsPerDay,
  'deleted_by': by,
};

Future<FakeApi> api(Routes routes) => signedInApi({...courseRoutes(), ...routes});

Finder key(String k) => find.byKey(ValueKey(k));

Routes listing(List<Map<String, Object?>> rows) => {
  'GET /courses/c1/deleted': (o) async => json({'results': rows, 'next_cursor': null}),
};

void main() {
  testWidgets('course settings lead to the page; a restored row leaves it', (tester) async {
    final fake = await api({
      ...listing([rowJson('assignment', 'h1'), rowJson('reply', 'r1', title: '心得', parent: 'd1', by: null)]),
      'POST /assignments/h1/restore': (o) async => json(<String, Object>{}),
      'POST /discussions/d1/replies/r1/restore': (o) async => json(<String, Object>{}),
    });
    await bootApp(tester, fake, location: '/courses/c1/settings', size: const Size(1280, 1600));
    await tester.ensureVisible(key('recently-deleted'));
    await tester.tap(key('recently-deleted'));
    await tester.pumpAndSettle();
    expect(find.textContaining('作業 · 王老師 · '), findsOneWidget);
    expect(find.textContaining('回覆 · '), findsOneWidget);
    expect(find.textContaining('剩 29 天'), findsNWidgets(2));
    await tester.tap(key('restore-h1'));
    await tester.pumpAndSettle();
    expect(fake.calls('POST', '/assignments/h1/restore'), hasLength(1));
    expect(key('deleted-row-h1'), findsNothing);
    await tester.tap(key('restore-r1'));
    await tester.pumpAndSettle();
    expect(fake.calls('POST', '/discussions/d1/replies/r1/restore'), hasLength(1));
    expect(find.text('30 天內沒有刪除任何東西'), findsOneWidget);
  });

  testWidgets('a refusal is shown by its code and the row stays', (tester) async {
    final fake = await api({
      ...listing([rowJson('attendance', 'a1', title: '第一週')]),
      'POST /attendance/a1/restore': (o) async => FakeResponse.error(409, 'attendance.errNotOpenable'),
    });
    await bootApp(tester, fake, location: '/courses/c1/settings/deleted', size: const Size(320, 700));
    await tester.tap(key('restore-a1'));
    await tester.pumpAndSettle();
    expect(key('deleted-row-a1'), findsOneWidget);
    expect(find.text('已復原'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long names at 320 with large text do not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fake = await api(listing([rowJson('activity', 'q1', title: '很長的題目名稱' * 20, by: '名字很長的老師' * 5)]));
    await bootApp(tester, fake, location: '/courses/c1/settings/deleted', size: const Size(320, 700));
    expect(key('deleted-row-q1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a list that cannot be read, as in an archived course, says why', (tester) async {
    final fake = await api({'GET /courses/c1/deleted': (o) async => FakeResponse.error(409, 'courses.errArchived')});
    await bootApp(tester, fake, location: '/courses/c1/settings/deleted');
    expect(find.textContaining('封存'), findsWidgets);
  });
}
