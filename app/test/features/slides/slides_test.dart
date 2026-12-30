// Slides with live questions (SDD §22.51.3). The PDF conversion is faked: it needs a browser.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/features/slides/slides_page.dart';
import 'package:unicou_app/shared/pdf/pdf_slides.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

const _on = AppConfig(slidesEnabled: true);
const _wide = Size(1280, 900);

/// A 1×1 PNG: something Image.memory can decode.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

Routes _routes({List<Object> decks = const [], List<Object> questions = const []}) => {
  ...activityRoutes(activity: activityJson(status: 'open', withKey: false)),
  'GET /courses/c1/slides': (o) async => json({'results': decks, 'used_bytes': 0, 'quota_bytes': 100 * 1024 * 1024}),
  'POST /courses/c1/slides': (o) async => json({'id': 'd1'}, 201),
  'PUT /courses/c1/slides/d1/pages/1': (o) async => json({'page': 1, 'ready': false}, 201),
  'PUT /courses/c1/slides/d1/pages/2': (o) async => json({'page': 2, 'ready': true}, 201),
  'DELETE /courses/c1/slides/d1': (o) async => const FakeResponse(204),
  'GET /courses/c1/slides/d1': (o) async => json({
    'id': 'd1',
    'title': '第三週',
    'page_count': 2,
    'pages': [
      {'page': 1, 'url': '/api/v1/slides/pages/d1/1?t=a'},
      {'page': 2, 'url': '/api/v1/slides/pages/d1/2?t=b'},
    ],
    'questions': questions,
  }),
  'GET /slides/pages/d1/1?t=a': (o) async => FakeResponse(200, null, const {}, _png),
  'GET /slides/pages/d1/2?t=b': (o) async => FakeResponse(200, null, const {}, _png),
  'POST /courses/c1/slides/d1/pages/2/questions': (o) async => json(activityJson(status: 'open', withKey: false), 201),
  'POST /activities/q1/close': (o) async => json({'status': 'closing'}),
};

final _extra = [
  slidesPdfPickerProvider.overrideWithValue(() async => PickedPdf('第三週.pdf', 4, () async => Uint8List(4))),
  pdfSlidesConverterProvider.overrideWithValue(
    (pdf, {required maxPages, required maxPageBytes, required maxTotalBytes, required onProgress}) async => [
      SlidePageImage(Uint8List(3), 'image/webp'),
      SlidePageImage(Uint8List(5), 'image/jpeg'),
    ],
  ),
];

void main() {
  testWidgets('the live tab offers slides only when the server has them switched on', (tester) async {
    final api = await signedInApi(_routes());
    await bootApp(tester, api, location: '/courses/c1/live', size: _wide, settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('open-live-remote')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-live-slides')), findsNothing);
  });

  testWidgets('with the switch on, the entry is there', (tester) async {
    final api = await signedInApi(_routes());
    await bootApp(tester, api, location: '/courses/c1/live', size: _wide, config: _on, settle: false);
    await connectLive(tester, api);
    await showTool(tester, 'live-slides');
  });

  testWidgets('upload needs the rights tick, then creates the deck and sends every page', (tester) async {
    final api = await signedInApi(_routes());
    await bootApp(tester, api, location: '/courses/c1/live/slides', size: _wide, config: _on, extra: _extra);

    await tester.tap(find.byKey(const ValueKey('slides-upload')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/slides'), isEmpty);

    await tester.tap(find.byKey(const ValueKey('slides-rights')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('slides-upload')));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', '/courses/c1/slides').single), {
      'title': '第三週',
      'rights_confirmed': true,
      'pages': [
        {'content_type': 'image/webp', 'size': 3},
        {'content_type': 'image/jpeg', 'size': 5},
      ],
    });
    expect(api.calls('PUT', '/courses/c1/slides/d1/pages/1').single.contentType, 'image/webp');
    expect(api.calls('PUT', '/courses/c1/slides/d1/pages/2'), hasLength(1));
    expect(api.calls('DELETE', '/courses/c1/slides/d1'), isEmpty);
  });

  testWidgets('a page that fails to upload removes the half-made deck', (tester) async {
    final api = await signedInApi({
      ..._routes(),
      'PUT /courses/c1/slides/d1/pages/2': (o) async => FakeResponse.error(500, 'common.errInternal'),
    });
    await bootApp(tester, api, location: '/courses/c1/live/slides', size: _wide, config: _on, extra: _extra);
    await tester.tap(find.byKey(const ValueKey('slides-rights')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('slides-upload')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/slides/d1'), hasLength(1));
  });

  testWidgets('presenter: turn the page, ask on it with one press, stop', (tester) async {
    final api = await signedInApi(_routes());
    await bootApp(tester, api, location: '/courses/c1/live/slides/d1', size: _wide, config: _on, settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('slide-image-1')), findsOneWidget);
    for (final k in ['ask-single', 'ask-multi', 'ask-text']) {
      expect(find.byKey(ValueKey('slides-$k')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('slides-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('slide-image-2')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('slides-ask-single')));
    await tester.pumpAndSettle();
    expect(bodyOf(api.calls('POST', '/courses/c1/slides/d1/pages/2/questions').single), {'type': 'single'});
    // While it is open: stop and results instead of asking again.
    expect(find.byKey(const ValueKey('slides-ask-single')), findsNothing);
    expect(find.byKey(const ValueKey('slides-results')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('slides-stop')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/close'), hasLength(1));
  });
}
