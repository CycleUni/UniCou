// Projecting in a second browser window beside the console (SDD §22.83): web on a computer only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/core/platform/projector_window.dart';

import 'package:unicou_app/core/routing/router.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_projector_window.dart';
import '../peer/peer_fixtures.dart';

const _wide = Size(1280, 900);
const _button = ValueKey('live-projector-window');
const _blockedText = '瀏覽器擋下了新視窗，請允許這個網站開啟彈出式視窗後再試一次';

final _items = [setItemJson('a1', prompt: '第一題'), setItemJson('a2', prompt: '第二題'), setItemJson('a3', prompt: '第三題')];

/// The server keeps one cursor per account, as the real one does.
Future<FakeApi> _setApi({Map<String, Object?>? cursor}) {
  var shown = cursor ?? <String, Object?>{'activity_id': 'q1', 'item': 0, 'screens': 1};
  return signedInApi({
    ...activityRoutes(
      activity: {
        ...activityJson(status: 'open'),
        'kind': 'set',
        'title': '小考',
        'items': _items,
      },
    ),
    'GET /courses/c1/projector': (o) async => json(shown),
    'PUT /courses/c1/projector': (o) async => json(shown = {...bodyOf(o), 'screens': 1}),
  });
}

Future<void> _console(
  WidgetTester tester,
  FakeApi api,
  FakeProjectorWindow window, {
  TargetPlatform platform = TargetPlatform.windows,
}) async {
  await bootApp(
    tester,
    api,
    location: '/courses/c1/live',
    size: _wide,
    extra: browserWith(window, platform: platform),
    settle: false,
  );
  await connectLive(
    tester,
    api,
    activities: [liveActivity(kind: 'set', items: _items)],
  );
}

List<Object?> _moves(FakeApi api) => [for (final c in api.calls('PUT', '/courses/c1/projector')) bodyOf(c)];

void main() {
  testWidgets('the console opens the projector on the item shown, within the tap, and stays the console', (tester) async {
    final window = FakeProjectorWindow();
    final api = await _setApi();
    await _console(tester, api, window);

    await tester.tap(find.byKey(_button));
    // No frame, no microtask in between: a browser only allows a window asked for inside the tap.
    expect(window.opened, ['/courses/c1/live/q1/projector']);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-close')), findsNothing);
    expect(find.byKey(const ValueKey('console-item-nav')), findsOneWidget);
    expect(find.text(_blockedText), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // from "all" to an item
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('item-nav-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_button));
    expect(window.opened.last, matches(RegExp(r'^/courses/c1/live/q1/projector\?item=[12]$')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a blocked window is said, and the present button still projects here', (tester) async {
    final window = FakeProjectorWindow(blocked: true);
    final api = await _setApi();
    await _console(tester, api, window);
    await tester.tap(find.byKey(_button));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(_blockedText), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey('live-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-close')), findsOneWidget);
    expect(window.opened, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('picking an item in the console moves the open projector window to it', (tester) async {
    final window = FakeProjectorWindow();
    final api = await _setApi();
    await _console(tester, api, window);
    // Nothing of its own on a second screen yet: looking around moves nobody's projector.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_moves(api), isEmpty);

    await tester.tap(find.byKey(_button));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('item-nav-next')));
    await tester.pumpAndSettle();
    expect(_moves(api), hasLength(1));
    expect(_moves(api).single, {'activity_id': 'q1', 'item': isPositive});

    // The teacher closed the window: the console is on its own again.
    window.isOpen = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_moves(api), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a projector showing another activity is not pulled back by looking through this one', (tester) async {
    final window = FakeProjectorWindow();
    final api = await _setApi(cursor: {'activity_id': 'q2', 'item': 0, 'screens': 1});
    await _console(tester, api, window);
    await tester.tap(find.byKey(_button));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/projector'), isNotEmpty);
    expect(_moves(api), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  group('offered only where a second window exists and keeps the session', () {
    Future<Finder> consoleOf(WidgetTester tester, PlatformCapabilities caps, {String mode = 'cookie'}) async {
      final api = await _setApi();
      await bootApp(
        tester,
        api,
        location: '/courses/c1/live',
        size: _wide,
        extra: [
          platformCapabilitiesProvider.overrideWithValue(caps),
          projectorWindowProvider.overrideWithValue(FakeProjectorWindow()),
          webAuthModeProvider.overrideWithValue(mode),
        ],
        settle: false,
      );
      await connectLive(
        tester,
        api,
        activities: [liveActivity(kind: 'set', items: _items)],
      );
      expect(find.byKey(const ValueKey('live-projector')), findsOneWidget);
      return find.byKey(_button);
    }

    for (final p in [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux]) {
      testWidgets('browser on ${p.name}: offered', (tester) async {
        expect(await consoleOf(tester, PlatformCapabilities(isWeb: true, platform: p)), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('native app on ${p.name}: not offered', (tester) async {
        expect(await consoleOf(tester, PlatformCapabilities(isWeb: false, platform: p)), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }
    for (final p in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('browser on ${p.name}: not offered', (tester) async {
        expect(await consoleOf(tester, PlatformCapabilities(isWeb: true, platform: p)), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }
    testWidgets('tokens in memory only (bearer, the demo): a new window would ask to sign in, so not offered', (tester) async {
      const caps = PlatformCapabilities(isWeb: true, platform: TargetPlatform.windows);
      expect(await consoleOf(tester, caps, mode: 'bearer'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the other projectors with an address', () {
    Future<void> opens(WidgetTester tester, Key button, FakeProjectorWindow window, String location) async {
      expect(tester.takeException(), isNull);
      if (tester.view.physicalSize.width / tester.view.devicePixelRatio < 600) {
        expect(find.byTooltip('在新視窗投影'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        return;
      }
      await tester.ensureVisible(find.byKey(button));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(button));
      expect(window.opened, [location]);
      await tester.pumpWidget(const SizedBox());
    }

    testWidgets('peer review', (tester) async {
      final window = FakeProjectorWindow();
      final api = await signedInApi(peerStaffRoutes());
      await bootApp(tester, api, location: '/courses/c1/live/p1', size: _wide, extra: browserWith(window), settle: false);
      await connectLive(tester, api, activities: [livePeerJson()]);
      await opens(tester, _button, window, '/courses/c1/live/p1/peer-projector');
    });

    testWidgets('attendance code', (tester) async {
      final window = FakeProjectorWindow();
      final api = await signedInApi(attendanceRoutes());
      await bootApp(tester, api, location: '/courses/c1/attendance', size: _wide, extra: browserWith(window));
      await connectLive(tester, api, attendance: [liveSheet(code: true)]);
      await opens(tester, const ValueKey('show-code-window'), window, '/courses/c1/attendance/a1/code');
    });

    // The strips are single rows: a narrow browser window on a computer has no room for one more button.
    for (final size in [_wide, const Size(610, 844), const Size(400, 844)]) {
      testWidgets('class feedback, ${size.width.toInt()} wide', (tester) async {
        final window = FakeProjectorWindow();
        final api = await signedInApi(activityRoutes(list: [activityRow()]));
        await bootApp(tester, api, location: '/courses/c1/live', size: size, extra: browserWith(window), settle: false);
        await connectLive(tester, api);
        api.live.last.push('feedback.state', seq: 2, data: {'open': true, 'opened_at': 0, 'round': 1});
        await tester.pumpAndSettle();
        await opens(tester, const ValueKey('feedback-projector-window'), window, '/courses/c1/live/feedback');
      });

      testWidgets('question wall, ${size.width.toInt()} wide', (tester) async {
        final window = FakeProjectorWindow();
        final api = await signedInApi(activityRoutes(list: [activityRow()]));
        await bootApp(tester, api, location: '/courses/c1/live', size: size, extra: browserWith(window), settle: false);
        await connectLive(tester, api);
        api.live.last.push('qa.state', seq: 2, data: {'open': true, 'opened_at': 0, 'cleared': false});
        await tester.pumpAndSettle();
        await opens(tester, const ValueKey('qa-projector-window'), window, '/courses/c1/live/qa-projector');
      });

      testWidgets('slides, ${size.width.toInt()} wide', (tester) async {
        final window = FakeProjectorWindow();
        final api = await signedInApi({
          ...activityRoutes(),
          'GET /courses/c1/slides': (o) async => json({
            'results': [
              {'id': 'd1', 'title': '第三週', 'page_count': 2, 'bytes': 1000, 'ready': true, 'created_at': 0},
            ],
            'used_bytes': 1000,
            'quota_bytes': 100 * 1024 * 1024,
          }),
        });
        await bootApp(
          tester,
          api,
          location: '/courses/c1/live/slides',
          size: size,
          config: const AppConfig(webAuthMode: 'cookie', slidesEnabled: true),
          extra: browserWith(window),
        );
        await opens(tester, const ValueKey('slides-present-window-d1'), window, '/courses/c1/live/slides/d1');
      });
    }
  });

  group('in the window itself', () {
    Future<(FakeApi, FakeProjectorWindow)> own(WidgetTester tester) async {
      final window = FakeProjectorWindow(isOwn: true);
      final api = await _setApi();
      await bootApp(tester, api, location: '/courses/c1/live/q1/projector?item=1', size: _wide, extra: browserWith(window), settle: false);
      await connectLive(
        tester,
        api,
        activities: [liveActivity(kind: 'set', items: _items)],
      );
      return (api, window);
    }

    testWidgets('it follows the console over its own socket: the item, the reveal, the close', (tester) async {
      final (api, _) = await own(tester);
      expect(find.text('第 2 / 3 題'), findsOneWidget);
      api.live.last.push('projector.cursor', data: {'activity_id': 'q1', 'item': 2, 'screens': 1});
      await tester.pumpAndSettle();
      expect(find.text('第 3 / 3 題'), findsOneWidget);

      expect(find.byKey(const ValueKey('correct-0')), findsNothing);
      api.live.last.push(
        'activity.updated',
        seq: 2,
        data: {
          'activity_id': 'q1',
          'run_no': 1,
          'phase': 'open',
          'opened_at': 0,
          'ends_at': DateTime.now().millisecondsSinceEpoch + 60000,
          'allow_revise': false,
          'revealed': true,
          'show_names': false,
        },
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('correct-0')), findsOneWidget);
      api.live.last.push('activity.closed', seq: 3, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'manual'});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('projector-phase')), findsOneWidget);

      // The clicker: its own step, reported for the phone remote.
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(find.text('第 2 / 3 題'), findsOneWidget);
      expect(_moves(api).last, {'activity_id': 'q1', 'item': 1});
      await tester.pumpWidget(const SizedBox());
    });

    for (final way in ['button', 'Esc']) {
      testWidgets('$way closes the window and never shows a console', (tester) async {
        final (_, window) = await own(tester);
        if (way == 'Esc') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.tap(find.byKey(const ValueKey('projector-close')));
        }
        await tester.pump();
        expect(window.closes, 1);
        // Still here: the browser refused. The question goes, the words say what to do, no console appears.
        await tester.pumpAndSettle(const Duration(seconds: 1));
        expect(find.text('可以關閉這個視窗了。'), findsOneWidget);
        expect(find.byKey(const ValueKey('projector-prompt')), findsNothing);
        expect(find.byKey(const ValueKey('live-reveal')), findsNothing);
        // And it can be tried again.
        await tester.tap(find.byKey(const ValueKey('projector-close')));
        await tester.pump();
        expect(window.closes, 2);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('the attendance code closes its window when the sheet is stopped, instead of showing the class list', (tester) async {
      final window = FakeProjectorWindow(isOwn: true);
      final now = DateTime.now().millisecondsSinceEpoch;
      final api = await signedInApi({
        ...attendanceRoutes(),
        'GET /attendance/a1/code': (o) async => json({
          'server_now': now,
          'step_ms': 10000,
          'grace_ms': 5000,
          'codes': [
            {'code': '120034', 'starts_at': now, 'ends_at': now + 10000},
          ],
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/attendance/a1/code', size: _wide, extra: browserWith(window), settle: false);
      await connectLive(tester, api, attendance: [liveSheet(code: true)], settle: false);
      expect(find.byKey(const ValueKey('projected-code')), findsOneWidget);
      api.live.last.push('attendance.closed', seq: 2, data: {'attendance_id': 'a1', 'closed_at': 1});
      await pumpFrames(tester);
      expect(window.closes, 1);
      expect(find.byKey(const ValueKey('projector-attendance-closed')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('results opened over the slides go back to the slides, not out of the window', (tester) async {
      final window = FakeProjectorWindow(isOwn: true);
      final api = await _setApi();
      final c = await bootApp(tester, api, location: '/courses/c1/live/feedback', size: _wide, extra: browserWith(window), settle: false);
      await connectLive(
        tester,
        api,
        activities: [liveActivity(kind: 'set', items: _items)],
      );
      c.read(routerProvider).push('/courses/c1/live/q1/projector').ignore();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('projector-prompt')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('projector-prompt')), findsNothing);
      expect(window.closes, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(window.closes, 1);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
