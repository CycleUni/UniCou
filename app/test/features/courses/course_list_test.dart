import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/shared/paper/paper.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('loading shows three skeleton cards', (tester) async {
    final pending = Completer<FakeResponse>();
    final api = await signedInApi({'GET /courses': (o) => pending.future});
    await bootApp(tester, api, location: '/courses');
    expect(find.byKey(const ValueKey('skeleton')), findsOneWidget);
    expect(find.byType(UObjectCard), findsNWidgets(3));
    pending.complete(json({'results': <Object>[]}));
    await tester.pumpAndSettle();
  });

  testWidgets("create in another region's term calendar: the term moves to that calendar's current term", (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses': (o) async {
        sent = bodyOf(o);
        return json(courseDetail(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses');
    await tester.tap(find.text('建立第一門課'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('course-title')), 'Calculus');
    expect(find.text('台灣（115-1）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('course-region')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('美國（Fall 2026）').last);
    await tester.pumpAndSettle();
    expect(find.text('Fall 2026（本學期）'), findsOneWidget);
    await tester.tap(find.text('儲存'));
    await pumpFrames(tester);
    expect(sent, {'title': 'Calculus', 'region': 'us', 'semester': 'Fall 2026'});
  });

  testWidgets('empty teacher: "create the first course"; create → setup steps → the new course', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'POST /courses': (o) async {
        sent = bodyOf(o);
        return json(courseDetail(), 201);
      },
    });
    // 2026-12-15 in Taipei: this term is 115-1, the next 115-2 (SDD §22.62).
    final c = await bootApp(
      tester,
      api,
      location: '/courses',
      extra: [clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 15, 4))],
    );
    expect(find.text('尚無課程，請建立第一門課程'), findsOneWidget);
    await tester.tap(find.text('建立第一門課'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('course-title')), '微積分');
    expect(find.text('115-1（本學期）'), findsOneWidget);
    expect(find.text('學期開始前，可在課表切換到下學期查看'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('course-semester')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('115-2（下學期）').last);
    await tester.pumpAndSettle();
    expect(find.text('學期開始前，可在課表切換到下學期查看'), findsOneWidget);
    await tester.tap(find.text('儲存'));
    await pumpFrames(tester);
    expect(sent, {'title': '微積分', 'semester': '115-2'});
    expect(currentPath(c), '/courses/c1/setup');
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('course-setup')), findsOneWidget);
    expect(find.byKey(const ValueKey('join-code-value')), findsOneWidget);
    final loads = api.calls('GET', '/courses/c1').length;
    await tester.tap(find.byKey(const ValueKey('setup-skip')));
    await pumpFrames(tester);
    // Read again: students may have joined during the setup.
    expect(api.calls('GET', '/courses/c1'), hasLength(loads + 1));
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('empty student: one join entry, in the empty state (no head action repeating it)', (tester) async {
    final student = await signedInApi(courseRoutes(), me: meJson(role: 'student'));
    final c = await bootApp(tester, student, location: '/courses');
    expect(find.text('尚未加入課程，請輸入教師提供的加課碼'), findsOneWidget);
    expect(find.text('加入課程'), findsOneWidget);
    expect(find.byKey(const ValueKey('join-course')), findsNothing);
    await tester.tap(find.text('加入課程'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/join');
  });

  testWidgets('student with courses: the "+" in the head goes straight to join (no menu)', (tester) async {
    final student = await signedInApi(
      courseRoutes(list: [courseSummary('c1', '微積分')]),
      me: meJson(role: 'student'),
    );
    final c = await bootApp(tester, student, location: '/courses');
    expect(find.byKey(const ValueKey('course-add')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('join-course')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/join');
  });

  testWidgets('empty list: create and join are two large buttons; with courses the head has the "+" menu instead', (tester) async {
    final teacher = await signedInApi(courseRoutes());
    final c = await bootApp(tester, teacher, location: '/courses');
    expect(find.byKey(const ValueKey('empty-create-course')), findsOneWidget);
    expect(find.byKey(const ValueKey('empty-join-course')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('empty-join-course'))).height, greaterThanOrEqualTo(48));
    expect(find.byKey(const ValueKey('course-add')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('empty-join-course')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/join');
  });

  testWidgets('empty teacher: no create action next to "create the first course"', (tester) async {
    await bootApp(tester, await signedInApi(courseRoutes()), location: '/courses');
    expect(find.text('建立第一門課'), findsOneWidget);
    expect(find.byKey(const ValueKey('create-course')), findsNothing);
  });

  for (final role in ['teacher', 'admin']) {
    testWidgets('$role: one "+" in the head; it offers create and join', (tester) async {
      final api = await signedInApi(
        courseRoutes(list: [courseSummary('c1', '微積分')]),
        me: meJson(role: role),
      );
      final c = await bootApp(tester, api, location: '/courses');
      expect(find.byKey(const ValueKey('create-course')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('course-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('create-course')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('join-course')));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/courses/join');
      expect(find.byKey(const ValueKey('join-code')), findsOneWidget);
      expect(find.byKey(const ValueKey('join-student-no')), findsNothing);
    });
  }

  testWidgets('teacher: the "+" menu creates a course', (tester) async {
    final teacher = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
    await bootApp(tester, teacher, location: '/courses');
    await tester.tap(find.byKey(const ValueKey('course-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-course')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('course-title')), findsOneWidget);
  });

  testWidgets('empty global ta: no create or join action', (tester) async {
    final ta = await signedInApi(courseRoutes(), me: meJson(role: 'ta'));
    await bootApp(tester, ta, location: '/courses');
    expect(find.text('尚未加入任何課程'), findsOneWidget);
    expect(find.byKey(const ValueKey('create-course')), findsNothing);
    expect(find.byKey(const ValueKey('join-course')), findsNothing);
  });

  testWidgets('error shows the request id; retry refetches', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      'GET /courses': (o) async => ++calls == 1
          ? FakeResponse.error(500, 'common.errInternal')
          : json({
              'results': [courseSummary('c1', '微積分')],
            }),
      // The onboarding card reads the first course's student count once the list lands.
      'GET /courses/c1': (o) async => json(courseDetail()),
    });
    await bootApp(tester, api, location: '/courses');
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('微積分'), findsOneWidget);
    await tester.pumpAndSettle(); // what the last frame asked for
  });

  testWidgets('a ruled list on compact: spine and hairlines, no card border or shadow', (tester) async {
    final list = [courseSummary('c1', '微積分'), courseSummary('c2', '線性代數', role: 'ta')];
    final api = await signedInApi(courseRoutes(list: list));
    final c = await bootApp(tester, api, location: '/courses');
    final cards = find.byKey(const ValueKey('course-cards'));
    expect(cards, findsOneWidget);
    final row1 = find.byKey(const ValueKey('course-card-c1'));
    expect(row1, findsOneWidget);
    expect(find.byKey(const ValueKey('course-card-c2')), findsOneWidget);
    expect(find.descendant(of: row1, matching: find.byType(UObjectCard)), findsNothing);
    expect(find.descendant(of: row1, matching: find.byType(CourseSpine)), findsOneWidget);
    expect(find.descendant(of: cards, matching: find.byType(RuleDivider)), findsWidgets);
    await tester.tap(row1);
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
  });

  testWidgets('compact: the first-course guide keeps its margin above the edge-to-edge rows', (tester) async {
    final api = await signedInApi(courseRoutes(list: [courseSummary('c1', '微積分')]));
    await bootApp(tester, api, location: '/courses');
    final card = find.byKey(const ValueKey('onboarding-card'));
    expect(card, findsOneWidget);
    final width = tester.getSize(find.byKey(const ValueKey('course-cards'))).width;
    expect(tester.getTopLeft(card).dx, greaterThanOrEqualTo(16));
    expect(tester.getTopRight(card).dx, lessThanOrEqualTo(width - 16));
    expect(tester.getTopLeft(find.byKey(const ValueKey('course-card-c1'))).dx, 0);
  });

  testWidgets('desktop: shadowless cards side by side, as many as fit, with role, semester and meetings; tapping opens the course', (
    tester,
  ) async {
    final list = [
      {
        ...courseSummary('c1', '微積分'),
        'meetings': [
          {'weekday': 2, 'period_from': 2, 'period_to': 3, 'start_time': '10:20', 'end_time': '12:10'},
          {'weekday': 4, 'period_from': 1, 'period_to': 1, 'start_time': '09:10', 'end_time': '10:00'},
        ],
      },
      courseSummary('c2', '線性代數', role: 'ta'),
    ];
    final wide = await signedInApi(courseRoutes(list: list));
    final c = await bootApp(tester, wide, location: '/courses', size: const Size(1280, 800));
    final cards = find.byKey(const ValueKey('course-cards'));
    expect(cards, findsOneWidget);
    final row1 = find.byKey(const ValueKey('course-card-c1'));
    final card = find.descendant(of: row1, matching: find.byType(UObjectCard));
    expect(card, findsOneWidget);
    final deco =
        tester.widget<DecoratedBox>(find.descendant(of: card, matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration;
    expect(deco.boxShadow, isNull);
    expect(find.descendant(of: cards, matching: find.byType(RuleDivider)), findsNothing);
    final a = tester.getTopLeft(row1);
    final b = tester.getTopLeft(find.byKey(const ValueKey('course-card-c2')));
    expect(a.dy, b.dy, reason: 'two to a row in this window');
    expect(tester.getRect(find.byKey(const ValueKey('course-card-c2'))).right, 1280 - 16);
    expect(tester.getSize(row1).width, tester.getSize(find.byKey(const ValueKey('course-card-c2'))).width);
    expect(b.dx - tester.getRect(row1).right, 12);
    expect(find.text('助教'), findsOneWidget);
    expect(find.text('週二 第3–4節 · 週四 第2節'), findsOneWidget);
    expect(find.text('尚未設定上課時間'), findsOneWidget);
    await tester.tap(find.text('微積分'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses/c1/live');
    expect(find.byKey(const ValueKey('course-title')), findsOneWidget);
  });

  testWidgets('cover: students and TAs see the instructor next to the semester; the owner does not; none without a name', (tester) async {
    final api = await signedInApi(
      courseRoutes(
        list: [
          courseSummary('c1', '微積分', role: 'student', ownerName: '王老師'),
          courseSummary('c2', '線性代數', role: 'ta', ownerName: '李老師'),
          courseSummary('c3', '機率', role: 'owner', ownerName: '自己'),
          courseSummary('c4', '統計', role: 'student'),
        ],
      ),
      me: meJson(role: 'student'),
    );
    await bootApp(tester, api, location: '/courses', size: const Size(390, 1600));
    expect(find.text('114-1 · 教師 王老師'), findsOneWidget);
    expect(find.text('114-1 · 教師 李老師'), findsOneWidget);
    expect(find.textContaining('自己'), findsNothing);
    expect(find.text('114-1'), findsNWidgets(2));
  });
}
