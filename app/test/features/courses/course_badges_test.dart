import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

void main() {
  testWidgets('student phone: 作業 and 討論 carry counts; opening 討論 clears its count', (tester) async {
    var discussions = 3;
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'GET /courses/c1/badges': (o) async => json({'announcements': 0, 'assignments': 2, 'discussions': discussions}),
      'PUT /courses/c1/discussions/seen': (o) async {
        discussions = 0;
        return FakeResponse(204, null);
      },
      'GET /courses/c1/discussions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-badge-討論')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-badge-測驗')), findsNothing); // no exam running

    await tester.tap(find.text('討論').first);
    await pumpFrames(tester);
    expect(api.calls('PUT', '/courses/c1/discussions/seen'), hasLength(1));
    expect(find.byKey(const ValueKey('nav-badge-討論')), findsNothing);
    expect(find.byKey(const ValueKey('nav-badge-作業')), findsOneWidget);
  });

  testWidgets('counts above 9 read 9+', (tester) async {
    await pumpApp(tester, const UBadge(count: 12, inline: true, child: Text('討論')));
    expect(find.text('9+'), findsOneWidget);
    await pumpApp(tester, const UBadge(count: 7, inline: true, child: Text('討論')));
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('不是登入狀態的錯誤頁給「前往登入」而不是只有重試', (tester) async {
    await pumpApp(
      tester,
      ErrorView(
        error: const AppError(code: 'common.errUnauthorized', status: 401),
        onRetry: () {},
      ),
    );
    expect(find.byKey(const ValueKey('error-sign-in')), findsOneWidget);
    expect(find.text('重試'), findsNothing);
  });

  testWidgets('the digit sits in the middle of its circle', (tester) async {
    await pumpApp(tester, const Center(child: UBadge(count: 3, inline: true, child: Text('作業'))));
    final digit = tester.getRect(find.text('3'));
    final pill = tester.getRect(find.ancestor(of: find.text('3'), matching: find.byType(Container)).first);
    expect(pill.size, const Size(16, 16));
    expect((digit.center.dx - pill.center.dx).abs(), lessThan(0.6));
    expect((digit.center.dy - pill.center.dy).abs(), lessThan(0.6));
  });
}
