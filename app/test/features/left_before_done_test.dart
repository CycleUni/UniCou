// The user leaves a page while its request is still running: what has to happen afterwards still happens, although
// the widget's `ref` is gone (it throws once the widget is disposed).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';
import 'exports/exports_test.dart' show exportRoutes, jobJson;

void main() {
  testWidgets('a download left halfway is still saved', (tester) async {
    final arrived = Completer<FakeResponse>();
    final api = await signedInApi({
      ...exportRoutes(() => [jobJson('e1')]),
      'GET /exports/e1/download': (o) => arrived.future,
    });
    final c = await bootApp(tester, api, location: '/courses/c1/stats/exports', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('download-e1')));
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();

    arrived.complete(FakeResponse(200, null, const {}, [1, 2, 3]));
    await tester.pumpAndSettle();
    expect(api.saved.single.bytes, [1, 2, 3]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a course joined after leaving the page still shows up in the course list', (tester) async {
    final joined = Completer<FakeResponse>();
    final api = await signedInApi({
      ...courseRoutes(detail: courseDetail(role: 'student')),
      'POST /courses/join': (o) => joined.future,
    }, me: meJson(role: 'student'));
    final c = await bootApp(tester, api, location: '/courses/join');
    await tester.enterText(find.byKey(const ValueKey('join-code')), 'abc123');
    await tester.pump();
    await tester.tap(find.widgetWithText(UButton, '加入'));
    await pumpFrames(tester);
    c.read(routerProvider).go('/courses');
    await tester.pumpAndSettle();
    final reads = api.calls('GET', '/courses').length;

    joined.complete(json({'course_id': 'c1', 'already_member': false}, 201));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses').length, greaterThan(reads));
    expect(tester.takeException(), isNull);
  });
}
