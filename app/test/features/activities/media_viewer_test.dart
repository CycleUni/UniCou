import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/features/activities/media_viewer.dart';
import 'package:unicou_app/features/question_types/hotspot.dart';
import 'package:unicou_app/features/question_types/hotspot_view.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

/// 400 × 200.
Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 400, 200), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(400, 200);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

final _viewer = find.byKey(const ValueKey('media-viewer'));

Future<void> _load(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  await tester.pumpAndSettle();
}

double _scale(WidgetTester tester) =>
    tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.getMaxScaleOnAxis();

void main() {
  late Uint8List png;

  Future<void> pump(WidgetTester tester, Widget child) async {
    png = (await tester.runAsync(_png))!;
    await pumpApp(
      tester,
      UPage(body: Center(child: child)),
      overrides: [mediaBytesProvider('f1').overrideWith((_) => png)],
    );
    await _load(tester);
  }

  testWidgets('a tap opens the picture over the whole window, filled to its width', (tester) async {
    await pump(tester, const MediaImage(fileId: 'f1', height: 48, label: 'Map'));
    expect(find.byType(ZoomMark), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('media-f1')));
    await _load(tester);
    expect(tester.getSize(_viewer), const Size(390, 844));
    // The whole picture, as wide as the phone, in its own proportions.
    expect(tester.getSize(find.byKey(const ValueKey('media-viewer-image'))), const Size(390, 195));
    expect(find.bySemanticsLabel('Map'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('media-viewer-close')));
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
  });

  testWidgets('buttons and a double tap zoom; it cannot go below the whole picture', (tester) async {
    await pump(tester, const MediaImage(fileId: 'f1'));
    await tester.tap(find.byKey(const ValueKey('media-f1')));
    await _load(tester);
    expect(tester.widget<UIconButton>(find.byKey(const ValueKey('media-viewer-out'))).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('media-viewer-in')));
    await tester.pumpAndSettle();
    expect(_scale(tester), closeTo(1.6, 0.01));
    await tester.tap(find.byKey(const ValueKey('media-viewer-out')));
    await tester.pumpAndSettle();
    expect(_scale(tester), closeTo(1, 0.01));
    final middle = tester.getCenter(_viewer);
    await tester.tapAt(middle);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(middle);
    await tester.pumpAndSettle();
    expect(_scale(tester), closeTo(2.5, 0.01));
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byKey(const ValueKey('media-viewer-in')), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    expect(_scale(tester), closeTo(MediaViewer.maxScale, 0.01));
  });

  testWidgets('Esc closes it', (tester) async {
    await pump(tester, const MediaImage(fileId: 'f1'));
    await tester.tap(find.byKey(const ValueKey('media-f1')));
    await _load(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_viewer, findsNothing);
  });

  testWidgets('an option picture enlarges without choosing the option', (tester) async {
    var chosen = 0;
    await pump(
      tester,
      URow(
        onTap: () => chosen++,
        title: const Row(
          children: [
            Text('A'),
            MediaImage(fileId: 'f1', height: 48),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('media-f1')));
    await _load(tester);
    expect(_viewer, findsOneWidget);
    expect(chosen, 0);
  });

  for (final (name, after) in [
    ('goes away', const SizedBox.shrink()),
    ('is hidden', const Visibility(visible: false, maintainState: true, child: MediaImage(fileId: 'f1'))),
  ]) {
    testWidgets('it closes when the picture in the page $name', (tester) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await pump(
        tester,
        ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, on, _) => on ? const Visibility(maintainState: true, child: MediaImage(fileId: 'f1')) : after,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('media-f1')));
      await _load(tester);
      expect(_viewer, findsOneWidget);
      shown.value = false;
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
    });
  }

  testWidgets('a hotspot has its own button: enlarging does not answer, and shows the marks', (tester) async {
    TapPoint? answer;
    await pump(tester, HotspotImage(fileId: 'f1', mine: (x: 0.5, y: 0.5), onTap: (p, _) => answer = p));
    await tester.tap(find.byKey(const ValueKey('hotspot-zoom')));
    await _load(tester);
    expect(_viewer, findsOneWidget);
    expect(find.descendant(of: _viewer, matching: find.byType(CustomPaint)), findsWidgets);
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('media-viewer-image'))));
    await tester.pumpAndSettle();
    expect(answer, isNull);
  });

  testWidgets('no button where a picture must not be enlarged (the projector)', (tester) async {
    await pump(tester, const HotspotImage(fileId: 'f1', zoomable: false));
    expect(find.byKey(const ValueKey('hotspot-zoom')), findsNothing);
  });
}
