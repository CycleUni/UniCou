// SDD §22.51.3: the page a question was asked on, above the student's question.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

const _on = AppConfig(slidesEnabled: true);

/// A 1×1 PNG: something Image.memory can decode.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

Future<FakeApi> _student({Object? url = '/api/v1/slides/pages/d1/2?t=a', Routes extra = const {}}) => signedInApi({
  ...activityRoutes(
    role: 'student',
    activity: activityJson(status: 'open', withKey: false),
  ),
  'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
  'GET /activities/q1/slide': (o) async => json({'url': url}),
  'GET /slides/pages/d1/2?t=a': (o) async => FakeResponse(200, null, const {}, _png),
  ...extra,
}, me: meJson(id: 's1', role: 'student'));

Future<void> _open(
  WidgetTester tester,
  FakeApi api, {
  AppConfig config = _on,
  String kind = 'quick',
  Size size = const Size(390, 844),
}) async {
  await bootApp(tester, api, location: '/courses/c1/live', size: size, config: config, settle: false);
  await connectLive(tester, api, activities: [liveActivity(kind: kind)]);
  await tester.pumpAndSettle();
}

final _slide = find.byKey(const ValueKey('question-slide'));
final _prompt = find.byKey(const ValueKey('answer-prompt'));

void main() {
  testWidgets('the page stands above the question and opens large; enlarging asks for nothing again', (tester) async {
    final api = await _student();
    await _open(tester, api);
    // The picture has no width until it is decoded.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(_slide).dy, lessThanOrEqualTo(tester.getTopLeft(_prompt).dy));
    await tester.tap(_slide);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-viewer')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('media-viewer-close')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1/slide'), hasLength(1));
    expect(api.calls('GET', '/slides/pages/d1/2?t=a'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no page, or one that cannot be read: the question stands alone', (tester) async {
    for (final api in [
      await _student(url: null),
      await _student(extra: {'GET /activities/q1/slide': (o) async => FakeResponse.error(404, 'common.errNotFound')}),
      await _student(extra: {'GET /slides/pages/d1/2?t=a': (o) async => FakeResponse.error(403, 'upload.errNotAvailable')}),
    ]) {
      await _open(tester, api);
      expect(_slide, findsNothing);
      expect(_prompt, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('not asked for with slides off, nor for a question that cannot come from one', (tester) async {
    for (final (config, kind) in [(const AppConfig(), 'quick'), (_on, 'question')]) {
      final api = await _student();
      await _open(tester, api, config: config, kind: kind);
      expect(_prompt, findsOneWidget);
      expect(api.calls('GET', '/activities/q1/slide'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('360 wide with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await _student();
    await _open(tester, api, size: const Size(360, 640));
    expect(_slide, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
