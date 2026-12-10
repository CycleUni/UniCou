import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/media_image.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<Uint8List> _png(int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('projector: a huge question image and option images fit the screen, keep their ratio and need no scrolling', (tester) async {
    final big = (await tester.runAsync(() => _png(4000, 3000)))!;
    final requested = <String>[];
    final api = await signedInApi(
      activityRoutes(
        activity: {
          ...activityJson(status: 'open'),
          'items': [
            {
              ...itemJson(
                prompt: '看圖回答',
                options: [
                  {...optionJson('o1', '甲', correct: true), 'media_file_id': 'fo1'},
                  {...optionJson('o2', '乙', correct: false), 'media_file_id': 'fo2'},
                ],
              ),
              'media_file_id': 'fq',
            },
          ],
        },
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await bootApp(
      tester,
      api,
      location: '/courses/c1/live',
      size: const Size(1280, 720),
      settle: false,
      extra: [
        mediaBytesProvider.overrideWith((ref, k) async {
          requested.add(k.fileId);
          return big;
        }),
      ],
    );
    await connectLive(tester, api, activities: [liveActivity(withKey: true)]);
    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(requested.toSet(), {'fq', 'fo1', 'fo2'});
    final q = tester.getSize(find.descendant(of: find.byKey(const ValueKey('projector-media-fq')), matching: find.byType(Image)));
    expect(q.height, lessThanOrEqualTo(720 * 0.3));
    expect(q.width / q.height, closeTo(4 / 3, 0.02));
    final o = tester.getSize(find.descendant(of: find.byKey(const ValueKey('projector-media-fo1')), matching: find.byType(Image)));
    expect(o.height, lessThanOrEqualTo(96));
    expect(o.width, lessThanOrEqualTo(220));
    // The question block did not turn into a scroll view and nothing overflowed (the test fails on overflow errors).
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('vote-bars'))).bottom, lessThanOrEqualTo(720));
    await tester.pumpWidget(const SizedBox());
  });
}
