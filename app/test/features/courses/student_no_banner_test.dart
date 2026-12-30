import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// The student's banner from a server-shaped `GET /courses/{cid}` (SDD §22.69), and the re-read on `course.changed roster`.
void main() {
  Map<String, dynamic> detail(String? no, String? state) => {
    ...courseDetail(role: 'student'),
    'my_student_no': no,
    'my_student_no_state': state,
  };

  Future<FakeApi> open(WidgetTester tester, Map<String, dynamic> Function() current) async {
    final api = await signedInApi({...courseRoutes(), 'GET /courses/c1': (o) async => json(current())});
    await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 900));
    await connectLive(tester, api);
    return api;
  }

  Future<void> hint(WidgetTester tester, FakeApi api) async {
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'roster'});
    await tester.pumpAndSettle();
  }

  testWidgets('a conflict shows the banner, and it goes once staff confirm the number', (tester) async {
    var now = detail('B1', 'conflict');
    final api = await open(tester, () => now);
    expect(find.byKey(const ValueKey('my-student-no-conflict')), findsOneWidget);
    expect(find.text('學號 B1 與名單中的另一筆資料衝突。請聯絡教師處理，以免成績記錄至其他帳號。'), findsOneWidget);
    now = detail('B1', 'confirmed');
    await hint(tester, api);
    expect(find.byKey(const ValueKey('my-student-no-conflict')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a typed-in number says it is not confirmed; a cleared number says nothing', (tester) async {
    var now = detail('B1', 'claimed');
    final api = await open(tester, () => now);
    expect(find.byKey(const ValueKey('my-student-no-claimed')), findsOneWidget);
    now = detail(null, null);
    await hint(tester, api);
    expect(find.byKey(const ValueKey('my-student-no-claimed')), findsNothing);
    expect(find.byKey(const ValueKey('my-student-no-conflict')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
