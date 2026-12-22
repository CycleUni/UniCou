import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/core/theme/projector_scale.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/projector/projector_platform.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';

import '../../helpers/fake_projector_platform.dart';
import '../../helpers/pump.dart';

/// The three shapes a classroom has: a 16:9 wall display, a 4:3 projector and an upright tablet.
const projectorSizes = {
  '16:9': Size(1920, 1080),
  '16:9 small': Size(1280, 720),
  '4:3': Size(1024, 768),
  'portrait': Size(768, 1024),
  'phone': Size(390, 844),
};

Widget shell({Widget? empty, Widget? bottom, Widget? trailing, String? title}) => ProjectorMode(
  child: Builder(
    builder: (context) => ProjectorShell(
      title: title,
      trailing: trailing,
      empty: empty,
      bottom: bottom,
      child: Center(
        child: Text('Hello', key: const ValueKey('body'), style: Theme.of(context).textTheme.headlineMedium),
      ),
    ),
  ),
);

void main() {
  testWidgets('the main text comes out at the font size of the screen, on every shape', (tester) async {
    for (final e in projectorSizes.entries) {
      await pumpApp(tester, shell(), size: e.value);
      final style = tester.widget<Text>(find.byKey(const ValueKey('body'))).style!;
      final scaled = MediaQuery.textScalerOf(tester.element(find.byKey(const ValueKey('body')))).scale(style.fontSize!);
      expect(scaled, closeTo(projectorFontSize(e.value), 0.01), reason: e.key);
      expect(scaled, greaterThanOrEqualTo(28), reason: e.key);
    }
  });

  testWidgets('top bar, body, bottom and empty slots fit every shape without overflow or scrolling', (tester) async {
    for (final e in projectorSizes.entries) {
      await pumpApp(
        tester,
        shell(title: 'A fairly long course title for the projector', trailing: const Text('12 / 30'), bottom: const Text('footer')),
        size: e.value,
      );
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.byType(Scrollable), findsNothing, reason: e.key);
      expect(find.byKey(const ValueKey('projector-close')), findsOneWidget);
      expect(find.text('footer'), findsOneWidget);
      // The content stays inside the screen with the margins left free.
      final inset = projectorSafeInsets(e.value);
      final body = tester.getRect(find.byKey(const ValueKey('body')));
      expect(body.left, greaterThanOrEqualTo(inset.left - 0.5), reason: e.key);
      expect(body.right, lessThanOrEqualTo(e.value.width - inset.right + 0.5), reason: e.key);
    }
  });

  testWidgets('an empty slot replaces the body', (tester) async {
    await pumpApp(
      tester,
      shell(
        empty: const ProjectorEmpty(text: 'Nothing yet', hint: 'Open the app'),
      ),
      size: projectorSizes['4:3']!,
    );
    expect(find.text('Nothing yet'), findsOneWidget);
    expect(find.text('Open the app'), findsOneWidget);
    expect(find.byKey(const ValueKey('body')), findsNothing);
  });

  testWidgets('without a course the top bar shows no connection badge and does not need a live provider', (tester) async {
    await pumpApp(tester, shell(), size: projectorSizes['16:9']!);
    expect(find.byKey(const ValueKey('projector-status')), findsNothing);
  });

  testWidgets('ProjectorFit scales a tall column down to the room and never grows it', (tester) async {
    await pumpApp(
      tester,
      ProjectorMode(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 200,
            child: Align(
              alignment: Alignment.topLeft,
              child: ProjectorFit(
                maxHeight: 100,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [for (var i = 0; i < 10; i++) const SizedBox(height: 50, child: Text('row'))],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.descendant(of: find.byType(ProjectorFit), matching: find.byType(FittedBox))).height,
      lessThanOrEqualTo(100.01),
    );
  });

  // Leaving: every path (close button, Esc, system back) goes through the shell's one guarded
  // exit, so a double tap cannot pop the page under the projector as well.
  Future<void> pumpPushed(WidgetTester tester, FakePlatform platform) async {
    await pumpApp(
      tester,
      Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open-projector'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => shell())),
          child: const Text('console'),
        ),
      ),
      size: projectorSizes['16:9']!,
      overrides: [projectorPlatformProvider.overrideWithValue(platform)],
    );
    await tester.tap(find.byKey(const ValueKey('open-projector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('projector-close')), findsOneWidget);
  }

  testWidgets('the close button leaves once, even tapped twice', (tester) async {
    final platform = FakePlatform();
    await pumpPushed(tester, platform);
    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.tap(find.byKey(const ValueKey('projector-close')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('console'), findsOneWidget);
    expect(platform.calls, ['enter', 'exit']);
  });

  testWidgets('Esc leaves', (tester) async {
    await pumpPushed(tester, FakePlatform());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('console'), findsOneWidget);
  });

  testWidgets('the system back leaves', (tester) async {
    await pumpPushed(tester, FakePlatform());
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('console'), findsOneWidget);
  });

  testWidgets('with nothing to pop, leaving goes to the fallback instead of sticking', (tester) async {
    final router = GoRouter(
      initialLocation: '/projector',
      routes: [
        GoRoute(
          path: '/projector',
          builder: (_, _) => ProjectorMode(
            child: ProjectorShell(
              courseId: 'c1',
              child: const Center(child: Text('Hello')),
            ),
          ),
        ),
        GoRoute(
          path: '/courses/:cid/live',
          builder: (_, _) => const Scaffold(body: Text('live tab')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [projectorPlatformProvider.overrideWithValue(FakePlatform())],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh', 'TW'),
          supportedLocales: supportedLocales,
          localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('projector-close')));
    await tester.pumpAndSettle();
    expect(find.text('live tab'), findsOneWidget);
  });
}
