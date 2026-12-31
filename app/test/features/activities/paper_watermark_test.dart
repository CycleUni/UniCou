import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/theme/app_colors.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/features/activities/paper_watermark.dart';
import 'package:unicou_app/features/exam/exam_entry.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import '../exam/exam_answer_test.dart' show mine, studentApi;
import '../exam/exam_fixtures.dart';
import '../exam/exam_monitor_test.dart' show monitoredExam;

final _mark = find.byKey(const ValueKey('paper-watermark'));

Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 400, 200), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(400, 200);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<void> _load(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  await tester.pumpAndSettle();
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

class _Repaints extends CustomPainter {
  _Repaints(Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(_Repaints old) => false;
}

void main() {
  testWidgets('the text is painted over the paper again and again, at -30°, and is neither pressed nor read', (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await pumpApp(
      tester,
      Center(
        child: SizedBox(
          width: 600,
          height: 800,
          child: PaperWatermark(
            text: 'B123',
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps++),
          ),
        ),
      ),
      size: const Size(600, 800),
    );
    expect(tester.getSize(_mark), const Size(600, 800));
    expect(
      _mark,
      paints
        ..rotate(angle: -math.pi / 6)
        ..paragraph()
        ..paragraph(),
    );
    await tester.tapAt(const Offset(300, 400));
    expect(taps, 1);
    expect(find.bySemanticsLabel(RegExp('B123')), findsNothing);
    semantics.dispose();
  });

  testWidgets('without a text there is no mark; a mark that comes and goes keeps the paper’s state and layout', (tester) async {
    Future<void> show(String? text) => pumpApp(
      tester,
      Material(
        child: Center(
          child: PaperWatermark(
            text: text,
            child: const SizedBox(width: 200, child: TextField()),
          ),
        ),
      ),
    );
    await show(null);
    expect(_mark, findsNothing);
    await tester.enterText(find.byType(TextField), 'because');
    final at = tester.getRect(find.byType(TextField));
    for (final text in ['B123', '', 'B123', null]) {
      await show(text);
      expect(_mark, text == 'B123' ? findsOneWidget : findsNothing);
      expect(find.text('because'), findsOneWidget);
      expect(tester.getRect(find.byType(TextField)), at);
    }
  });

  testWidgets('neither a scroll nor a repaint of the paper paints the mark again', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final ink = ValueNotifier(0);
    addTearDown(ink.dispose);
    await pumpApp(
      tester,
      PaperWatermark(
        text: 'B123',
        // Something of the paper's that repaints without a boundary of its own.
        child: CustomPaint(
          painter: _Repaints(ink),
          child: SingleChildScrollView(
            controller: scroll,
            child: const SizedBox(height: 4000, width: 390, child: Text('q')),
          ),
        ),
      ),
    );
    final mark = tester.renderObject(_mark);
    var painted = 0;
    debugOnProfilePaint = (r) {
      if (r == mark) painted++;
    };
    addTearDown(() => debugOnProfilePaint = null);
    scroll.jumpTo(500);
    ink.value++;
    await tester.pump();
    debugOnProfilePaint = null;
    expect(painted, 0);
  });

  test('text keeps AA contrast', () {
    for (final (name, theme) in [('light', AppTheme.light()), ('dark', AppTheme.dark())]) {
      final c = theme.extension<AppColors>()!;
      final mark = c.ink.withValues(alpha: PaperWatermark.opacity);
      for (final (groundName, ground) in [('paper', c.paper), ('card', c.card)]) {
        for (final (textName, text) in [('ink', c.ink), ('inkSoft', c.inkSoft)]) {
          final ratio = _contrast(text, Color.alphaBlend(mark, ground));
          debugPrint('$name $textName on marked $groundName: ${ratio.toStringAsFixed(2)}');
          expect(ratio, greaterThanOrEqualTo(4.5), reason: '$name $textName on $groundName');
        }
      }
    }
  });

  testWidgets('a picture enlarged from a marked paper shows the mark; from elsewhere it does not', (tester) async {
    final png = (await tester.runAsync(_png))!;
    for (final text in ['B123', null]) {
      await pumpApp(
        tester,
        Scaffold(
          body: Center(
            child: PaperWatermark(
              text: text,
              child: const MediaImage(fileId: 'f1', height: 48),
            ),
          ),
        ),
        overrides: [mediaBytesProvider('f1').overrideWith((_) => png)],
      );
      await _load(tester);
      await tester.tap(find.byKey(const ValueKey('media-f1')));
      await _load(tester);
      final viewer = find.byKey(const ValueKey('media-viewer'));
      expect(viewer, findsOneWidget);
      // The page's own mark is behind the viewer, which fills the window.
      final over = find.ancestor(of: viewer, matching: find.byType(PaperWatermark));
      expect(tester.widget<PaperWatermark>(over).text, text);
      final overMark = find.descendant(of: over, matching: _mark);
      if (text == null) {
        expect(_mark, findsNothing);
      } else {
        expect(tester.getSize(overMark), const Size(390, 844));
        expect(overMark, paints..paragraph());
      }
      // Buttons still work under the mark.
      await tester.tap(find.byKey(const ValueKey('media-viewer-close')));
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('in the exam', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    /// The mark over the paper's own scroll view; null: none.
    Future<String?> open(
      WidgetTester tester, {
      bool watermark = true,
      String status = 'open',
      String? studentNo,
      bool handedIn = false,
      bool startedHere = false,
    }) async {
      final submission = handedIn ? submissionJson(status: 'submitted', submittedAt: DateTime.now().millisecondsSinceEpoch) : null;
      final api = await studentApi(
        {
          'GET /activities/q1/exam-entry': (o) async => json({
            'state': handedIn
                ? 'submitted'
                : startedHere
                ? 'ready'
                : 'started',
            'run_no': 1,
            'display_name': '學生甲',
            'student_no': studentNo,
          }),
          'GET /activities/q1/my-response': (o) async => json(mine(const [], submission: submission)),
        },
        exam: examJson(
          student: true,
          status: status,
          mySubmission: submission ?? submissionJson(),
          exam: {...monitoredExam, 'watermark': watermark},
        ),
      );
      if (startedHere) await const ExamEntryStore().start('s1', 'q1', 1);
      await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1600));
      await connectLive(tester, api);
      await tester.pumpAndSettle();
      final paper = find.byType(SingleChildScrollView).last;
      final text = PaperWatermark.textOf(tester.element(paper));
      expect(_mark, text == null ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      return text;
    }

    testWidgets('the student number, or without one the name', (tester) async {
      expect(await open(tester, studentNo: 'B123'), 'B123');
      expect(await open(tester, studentNo: ' '), '學生甲');
      expect(await open(tester), '學生甲');
    });

    testWidgets('started here but not read then, so the entry still says ready: the number all the same', (tester) async {
      expect(await open(tester, studentNo: 'B123', startedHere: true), 'B123');
    });

    testWidgets('after the hand-in too, while the exam is open', (tester) async {
      expect(await open(tester, studentNo: 'B123', handedIn: true), 'B123');
    });

    testWidgets('not without watermark, not once closed', (tester) async {
      expect(await open(tester, studentNo: 'B123', watermark: false), isNull);
      expect(await open(tester, studentNo: 'B123', status: 'closed'), isNull);
    });
  });
}
