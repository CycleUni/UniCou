import 'dart:ui' as ui;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/features/question_types/hotspot.dart';
import 'package:unicou_app/features/question_types/hotspot_editor.dart';
import 'package:unicou_app/features/question_types/hotspot_view.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

/// 400 × 200.
Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 400, 200), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(400, 200);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Map<String, dynamic> _item(String type) => {
  'id': 'i1',
  'type': type,
  'prompt': 'Where?',
  'max_chars': 1000,
  'require_image': false,
  'media_file_id': 'f1',
  'options': <Object>[],
};

Future<void> _loadImage(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

/// Taps the picture at fractions of its size.
Future<void> _tapAt(WidgetTester tester, double x, double y) async {
  final box = tester.getRect(find.byKey(const ValueKey('hotspot-surface')));
  await tester.tapAt(Offset(box.left + box.width * x, box.top + box.height * y));
  await tester.pump();
}

void main() {
  test('answers and stats read the way the server writes them', () {
    expect(
      Answer.fromJson({
        'point': {'x': 0.25, 'y': 1},
      }).point,
      (x: 0.25, y: 1.0),
    );
    expect(const Answer(point: (x: 0.25, y: 0.5)).toJson(), {
      'point': {'x': 0.25, 'y': 0.5},
    });
    expect(tapPoint(0.123456, 1.5), (x: 0.1235, y: 1.0));
    expect(
      ItemStats.fromJson({
        'item_id': 'i1',
        'points': [
          [0.1, 0.2],
        ],
      }).points,
      [(x: 0.1, y: 0.2)],
    );
    final spec = {
      'aspect': 0.5,
      'tolerance': 0.02,
      'regions': [
        {'shape': 'circle', 'x': 0.25, 'y': 0.5, 'r': 0.1},
        {'shape': 'rect', 'x': 0.1, 'y': 0.2, 'w': 0.3, 'h': 0.4},
      ],
    };
    final item = ActivityItem.fromJson({..._item('hotspot'), 'hotspot': spec});
    expect(item.toInput()['hotspot'], spec);
    expect(item.isUnsupported, isFalse);
    expect(ActivityItem.fromJson(_item('matrix')).isUnsupported, isTrue);
  });

  testWidgets('the console can show the right spot, as it can the right option', (tester) async {
    final patches = <Map<String, dynamic>>[];
    final row = {
      ...activityRow(status: 'open'),
      'items': [_item('hotspot')],
    };
    final api = await signedInApi({
      ...activityRoutes(list: [row]),
      'GET /activities/q1': (o) async => json(row),
      'PATCH /activities/q1/live': (o) async {
        patches.add(bodyOf(o));
        return json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'opened_at': 0, 'ends_at': null, 'revealed': true});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live/q1', settle: false, size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.byKey(const ValueKey('live-reveal')));
    await tester.pump(const Duration(seconds: 1));
    expect(patches, [
      {'revealed': true},
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('student taps the picture and submits where', (tester) async {
    final png = (await tester.runAsync(_png))!;
    Map<String, dynamic>? sent;
    String? header;
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
      'POST /activities/q1/responses': (o) async {
        sent = bodyOf(o);
        header = o.headers['X-UniCou-Item-Types'] as String?;
        return json({'response_id': 'r1', 'rev': 1, 'accepted_at': 1, 'ends_at': null, 'revise_allowed': false});
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(
      tester,
      api,
      location: '/courses/c1/live',
      settle: false,
      extra: [mediaBytesProvider.overrideWith((ref, k) async => png)],
    );
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [_item('hotspot')]),
      ],
    );
    await _loadImage(tester);
    // No text box, and nothing to send before a tap.
    expect(find.byKey(const ValueKey('answer-text')), findsNothing);
    await _tapAt(tester, 0.25, 0.5);
    await tester.ensureVisible(find.byKey(const ValueKey('submit-answer')));
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    final point = (sent!['answer'] as Map)['point'] as Map;
    expect(point['x'] as num, closeTo(0.25, 0.01));
    expect(point['y'] as num, closeTo(0.5, 0.01));
    expect(header, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keyboard: arrow keys move a cursor, Enter places the answer; a screen reader can tap and hears where', (tester) async {
    final png = (await tester.runAsync(_png))!;
    final placed = <TapPoint>[];
    TapPoint? mine;
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mediaBytesProvider.overrideWith((ref, k) async => png)],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: StatefulBuilder(
                  builder: (context, set) => HotspotImage(
                    fileId: 'f1',
                    mine: mine,
                    onTap: (p, _) => set(() {
                      mine = p;
                      placed.add(p);
                    }),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _loadImage(tester);
    // Focus the picture (a tap places an answer too), then clear it from the record.
    await _tapAt(tester, 0.5, 0.5);
    placed.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(placed, isEmpty); // moving only moves the cursor
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(placed.single, (x: 0.54, y: 0.52));
    // Shift moves in big steps; Space places as well.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(placed.last, (x: 0.44, y: 0.52));
    // Never outside the picture.
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(placed.last.y, 0.0);
    // Screen reader: one node with where the answer is and a tap action.
    final node = tester.getSemantics(find.bySemanticsLabel('Hotspot question picture'));
    expect(node.label, 'Hotspot question picture');
    expect(node.value, contains('44% across'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an activity of a kind this App does not know offers the update', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(role: 'student'),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(kind: 'debate')]);
    await tester.pumpAndSettle();
    expect(find.text('這是新類型的活動，請更新 App（網頁版重新整理）後再開啟。'), findsOneWidget);
    expect(find.byKey(const ValueKey('get-newest-app')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a type this App does not know asks for an update instead of showing a text box', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        liveActivity(items: [_item('matrix')]),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('這一題是新的題型，請更新 App（網頁版重新整理）後再作答。'), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-text')), findsNothing);
    final submit = tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.byType(UButton)));
    expect(submit.onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('editor: a tap on the picture adds a region; the last one can be removed', (tester) async {
    final png = (await tester.runAsync(_png))!;
    var spec = const HotspotSpec();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mediaBytesProvider.overrideWith((ref, k) async => png)],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: StatefulBuilder(
                    builder: (context, set) => HotspotEditor(fileId: 'f1', spec: spec, onChanged: (s) => set(() => spec = s)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _loadImage(tester);
    await _tapAt(tester, 0.5, 0.5);
    expect(spec.regions.single.isCircle, isTrue);
    expect(spec.regions.single.x, closeTo(0.5, 0.01));
    expect(spec.aspect, closeTo(0.5, 0.01));
    await tester.tap(find.byKey(const ValueKey('hotspot-undo')));
    await tester.pump();
    expect(spec.regions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editor on a phone: every type can be chosen and nothing overflows', (tester) async {
    final api = await signedInApi(activityRoutes());
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(360, 1600));
    final hotspot = find.descendant(of: find.byKey(const ValueKey('act-type')), matching: find.text('熱點'));
    await tester.ensureVisible(hotspot);
    await tester.tap(hotspot);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
