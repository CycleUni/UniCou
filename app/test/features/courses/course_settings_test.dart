import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('staff see every group', (tester) async {
    final staff = await signedInApi(courseRoutes());
    await bootApp(tester, staff, location: '/courses/c1', size: const Size(1280, 800), settle: false);
    for (final t in ['上課', '作業與考試', '公告與討論', '學生與成績', '設定']) {
      expect(find.text(t), findsWidgets);
    }
  });

  testWidgets('students only see the shared tabs', (tester) async {
    final student = await signedInApi(
      courseRoutes(detail: courseDetail(role: 'student')),
      me: meJson(role: 'student'),
    );
    await bootApp(tester, student, location: '/courses/c1', size: const Size(1280, 800), settle: false);
    expect(find.text('學生名單'), findsNothing);
    expect(find.text('學生與成績'), findsNothing);
    // Settings is the student's own page now: the course details and leaving it.
    expect(find.text('設定'), findsWidgets);
    expect(find.text('即時'), findsWidgets);
    expect(find.text('作業'), findsWidgets);
  });

  testWidgets('a student deep-linking a staff tab sees a lock, not the page', (tester) async {
    final student = await signedInApi(
      courseRoutes(detail: courseDetail(role: 'student')),
      me: meJson(role: 'student'),
    );
    await bootApp(tester, student, location: '/courses/c1/roster');
    expect(find.text('僅教師與助教可使用此頁面'), findsOneWidget);
  });

  testWidgets('wide: the cards sit in two columns, delete on the right; compact stacks them', (tester) async {
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(1280, 900));
    expect(find.byKey(const ValueKey('settings-two-columns')), findsOneWidget);
    final info = tester.getTopLeft(find.byKey(const ValueKey('edit-course'))).dx;
    final folders = tester.getTopLeft(find.byKey(const ValueKey('folders-panel'))).dx;
    expect(folders, greaterThan(info));
    await tester.pumpWidget(const SizedBox());
    final api2 = await signedInApi(courseRoutes());
    await bootApp(tester, api2, location: '/courses/c1/settings');
    expect(find.byKey(const ValueKey('settings-two-columns')), findsNothing);
  });

  testWidgets('join code: shown, reset after confirming, disabled', (tester) async {
    var enabled = true;
    var code = 'ABC123';
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json(courseDetail(joinCode: code, enabled: enabled)),
      'POST /courses/c1/join-code': (o) async {
        code = 'XYZ789';
        enabled = true;
        return json({'join_code': code});
      },
      'DELETE /courses/c1/join-code': (o) async {
        enabled = false;
        return const FakeResponse(204);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/settings');
    expect(find.text('ABC123'), findsOneWidget);

    // Below the period table and meeting times.
    await tester.ensureVisible(find.byKey(const ValueKey('reset-join-code')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reset-join-code')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text('XYZ789'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('disable-join-code')));
    await tester.pumpAndSettle();
    // D31: disabling asks first, with the consequence stated.
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('join-code-disabled')), findsOneWidget);
    expect(find.text('啟用加課碼'), findsOneWidget);
  });

  testWidgets('join code: the invite link is copied with the code in it', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final api = await signedInApi(courseRoutes());
    await bootApp(tester, api, location: '/courses/c1/settings');
    await tester.ensureVisible(find.byKey(const ValueKey('copy-join-link')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copy-join-link')));
    await tester.pump();
    expect(copied, endsWith('/courses/join?code=ABC123'));
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('edit sends rev; a concurrent edit (409) offers a reload', (tester) async {
    var detailCalls = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async {
        detailCalls++;
        return json(courseDetail(rev: 3));
      },
      'PATCH /courses/c1': (o) async {
        expect(bodyOf(o), containsPair('rev', 3));
        expect(bodyOf(o), containsPair('title', '微積分（一）'));
        return FakeResponse.error(409, 'common.errConflict');
      },
    });
    await bootApp(tester, api, location: '/courses/c1/settings');
    await tester.tap(find.byKey(const ValueKey('edit-course')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('course-title')), '微積分（一）');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
    final before = detailCalls;
    await tester.tap(find.text('重新載入'));
    await tester.pumpAndSettle();
    expect(detailCalls, greaterThan(before));
  });

  testWidgets('a course you are not in shows the error with a way back', (tester) async {
    final api = await signedInApi({
      'GET /courses': (o) async => json({'results': <Object>[]}),
      'GET /courses/c1': (o) async => FakeResponse.error(403, 'common.errForbidden'),
    });
    final c = await bootApp(tester, api, location: '/courses/c1');
    // D35: a full-page explanation with a way back, not the raw forbidden error.
    expect(find.byKey(const ValueKey('course-forbidden')), findsOneWidget);
    expect(find.text('你已無法存取本課程'), findsOneWidget);
    await tester.tap(find.byType(UBackButton));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses');
  });

  testWidgets('title bar: wide windows show text on invite students, phones the icon with a tooltip', (tester) async {
    for (final (size, text) in [(const Size(1280, 900), true), (const Size(390, 844), false)]) {
      final api = await signedInApi(courseRoutes());
      await bootApp(tester, api, location: '/courses/c1/settings', size: size);
      expect(find.byKey(const ValueKey('invite-students')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('invite-students')), matching: find.text('邀請學生')),
        text ? findsOneWidget : findsNothing,
      );
      expect(find.byType(UIconButton).evaluate().any((e) => (e.widget as UIconButton).tooltip == '邀請學生'), !text);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
