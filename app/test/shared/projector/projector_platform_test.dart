import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/platform/keep_awake.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/projector/projector_platform.dart';
import 'package:unicou_app/shared/projector/projector_platform_stub.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_projector_platform.dart';
import '../../helpers/pump.dart';

void main() {
  Future<void> open(WidgetTester tester, ProjectorPlatform platform, {Size size = const Size(1280, 720)}) async {
    await pumpApp(
      tester,
      Builder(
        builder: (context) => UButton(
          key: const ValueKey('open'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ProjectorMode(child: ProjectorShell(child: SizedBox.expand())),
            ),
          ),
          label: const Text('open'),
        ),
      ),
      size: size,
      overrides: [projectorPlatformProvider.overrideWithValue(platform)],
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  testWidgets('entering keeps the screen awake, leaving lets it sleep again', (tester) async {
    final p = FakePlatform();
    await open(tester, p);
    expect(p.calls, ['enter']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(p.calls, ['enter', 'exit']);
  });

  testWidgets('F and the top-bar button toggle full screen', (tester) async {
    final p = FakePlatform();
    await open(tester, p);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.tap(find.byKey(const ValueKey('projector-fullscreen')));
    await tester.pump();
    expect(p.calls, ['enter', 'toggle', 'toggle']);
  });

  testWidgets('where full screen is impossible there is no button, no F and no hint for it', (tester) async {
    final p = FakePlatform(fullscreen: false);
    await open(tester, p);
    expect(find.byKey(const ValueKey('projector-fullscreen')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(p.calls, ['enter']);
    expect(find.textContaining('F 全螢幕'), findsNothing);
    expect(find.textContaining('Esc'), findsOneWidget);
  });

  testWidgets('a phone or tablet held upright is told to turn it, and is not locked', (tester) async {
    final p = FakePlatform(mobile: true);
    await open(tester, p, size: const Size(768, 1024));
    expect(find.textContaining('橫向'), findsOneWidget);
    expect(p.calls, ['enter'], reason: 'only the screen-on request; no orientation call');
  });

  group('native implementation', () {
    final log = <String>[];

    setUp(() {
      log.clear();
      KeepAwake.instance.reset();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') log.add('ui:${call.arguments}');
        if (call.method == 'SystemChrome.setEnabledSystemUIOverlays') log.add('overlays:${call.arguments}');
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.cycleuni.unicou/projector'),
        (call) async {
          log.add('${call.method}:${call.arguments}');
          return null;
        },
      );
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.cycleuni.unicou/projector'),
        null,
      );
    });

    test('enter: screen on and immersive sticky; exit restores the bars and lets the screen sleep', () async {
      final p = NativeProjectorPlatform();
      await p.enter();
      expect(log, ['keepAwake:true', 'ui:SystemUiMode.immersiveSticky']);
      log.clear();
      await p.exit();
      expect(log, ['ui:SystemUiMode.edgeToEdge', 'keepAwake:false'], reason: 'bars back, drawn over by the app as before');
    });

    test('toggling flips between immersive and normal', () async {
      final p = NativeProjectorPlatform();
      await p.enter();
      log.clear();
      await p.toggleFullscreen();
      expect(log.single, 'ui:SystemUiMode.edgeToEdge');
      await p.toggleFullscreen();
      expect(log.last, 'ui:SystemUiMode.immersiveSticky');
    });

    test('a projector page opened over another does not end its full screen when it closes', () async {
      final p = NativeProjectorPlatform();
      await p.enter();
      await p.enter();
      log.clear();
      await p.exit();
      expect(log, isEmpty);
      await p.exit();
      expect(log.last, 'keepAwake:false');
    });

    test('a runner without the channel is fine', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.cycleuni.unicou/projector'),
        null,
      );
      final p = NativeProjectorPlatform();
      await p.enter();
      await p.exit();
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      group('$platform', () {
        var full = false;

        setUp(() {
          full = false;
          debugDefaultTargetPlatformOverride = platform;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('com.cycleuni.unicou/projector'),
            (call) async {
              if (call.method == 'isFullscreen') return full;
              if (call.method == 'setFullscreen') full = call.arguments as bool;
              log.add('${call.method}:${call.arguments}');
              return null;
            },
          );
        });

        test('keeps the screen on; only F or the button makes the window full screen, and leaving gives it back', () async {
          final p = NativeProjectorPlatform();
          expect(p.canFullscreen, isTrue);
          expect(p.isMobile, isFalse);
          await p.enter();
          expect(log, ['keepAwake:true']);
          await p.toggleFullscreen();
          expect(full, isTrue);
          log.clear();
          await p.exit();
          expect(log, ['setFullscreen:false', 'keepAwake:false']);
        });

        test('a window that was full screen before the page stays so', () async {
          full = true;
          final p = NativeProjectorPlatform();
          await p.enter();
          await p.exit();
          expect(log, ['keepAwake:true', 'keepAwake:false']);
        });

        test('left with the window button meanwhile: F goes full screen again', () async {
          final p = NativeProjectorPlatform();
          await p.enter();
          await p.toggleFullscreen();
          full = false;
          await p.toggleFullscreen();
          expect(full, isTrue);
        });
      });
    }

    test('Linux has no runner: nothing at all', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final p = NativeProjectorPlatform();
      expect(p.canFullscreen, isFalse);
      await p.enter();
      await p.toggleFullscreen();
      await p.exit();
      expect(log, isEmpty);
    });
  });
}
