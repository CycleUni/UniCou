import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/projector/projector_keys.dart';
import 'package:unicou_app/shared/projector/projector_platform.dart';
import 'package:unicou_app/shared/projector/projector_shell.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_projector_platform.dart';
import '../../helpers/pump.dart';

void main() {
  test('projectorKeyFor: clicker keys step, Esc leaves, F toggles full screen, others are not ours', () {
    ProjectorKey? k(LogicalKeyboardKey key, {bool ctrl = false, bool alt = false, bool meta = false}) =>
        projectorKeyFor(key, control: ctrl, alt: alt, meta: meta);
    for (final next in [LogicalKeyboardKey.space, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.pageDown]) {
      expect(k(next), ProjectorKey.next, reason: '$next');
    }
    for (final prev in [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.pageUp]) {
      expect(k(prev), ProjectorKey.previous, reason: '$prev');
    }
    expect(k(LogicalKeyboardKey.escape), ProjectorKey.exit);
    expect(k(LogicalKeyboardKey.keyF), ProjectorKey.fullscreen);
    expect(k(LogicalKeyboardKey.keyA), isNull);
    expect(k(LogicalKeyboardKey.arrowUp), isNull);
    expect(k(LogicalKeyboardKey.keyF, ctrl: true), isNull, reason: 'Ctrl+F stays the browser\'s find');
    expect(k(LogicalKeyboardKey.arrowRight, alt: true), isNull, reason: 'Alt+→ is the browser\'s back/forward');
    expect(k(LogicalKeyboardKey.keyF, meta: true), isNull);
  });

  group('in the shell', () {
    final steps = <int>[];
    setUp(steps.clear);

    Widget page({bool withStep = true, Widget? body}) => ProjectorMode(
      child: ProjectorShell(onStep: withStep ? steps.add : null, child: body ?? const SizedBox.expand()),
    );

    /// The shell is the second route, so Esc has something to pop back to.
    Future<void> open(WidgetTester tester, Widget child, {Size size = const Size(1280, 720)}) async {
      await pumpApp(
        tester,
        Builder(
          builder: (context) => UButton(
            key: const ValueKey('open'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => child)),
            label: const Text('open'),
          ),
        ),
        size: size,
        overrides: [projectorPlatformProvider.overrideWithValue(FakePlatform())],
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
    }

    testWidgets('Space, → and PageDown step on; ← and PageUp step back', (tester) async {
      await open(tester, page());
      for (final k in [LogicalKeyboardKey.space, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.pageDown]) {
        await tester.sendKeyEvent(k);
      }
      for (final k in [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.pageUp]) {
        await tester.sendKeyEvent(k);
      }
      expect(steps, [1, 1, 1, -1, -1]);
    });

    testWidgets('Space steps even with a button focused, and does not also press it', (tester) async {
      var pressed = 0;
      await open(
        tester,
        page(
          body: UButton(key: const ValueKey('b'), onPressed: () => pressed++, label: const Text('b')),
        ),
      );
      // Tab until the focus is on the button (the close button comes first).
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<UButton>()?.key == const ValueKey('b')) break;
      }
      expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<UButton>()?.key, const ValueKey('b'));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(steps, [1, 1]);
      expect(pressed, 0, reason: 'a clicker\'s Space is a step, not a button press');
    });

    testWidgets('Esc leaves the page, also one with nothing to step through', (tester) async {
      await open(tester, page(withStep: false));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // nothing to step: ignored, no error
      expect(steps, isEmpty);
      expect(find.byType(ProjectorShell), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ProjectorShell), findsNothing);
      expect(find.byKey(const ValueKey('open')), findsOneWidget);
    });

    testWidgets('Esc and the close button do the same', (tester) async {
      await open(tester, page());
      await tester.tap(find.byKey(const ValueKey('projector-close')));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectorShell), findsNothing);
    });

    testWidgets('a text field keeps its keys: no stepping, no leaving', (tester) async {
      await open(tester, page(body: const UTextField(key: ValueKey('field'))));
      await tester.tap(find.byKey(const ValueKey('field')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(steps, isEmpty);
      expect(find.byType(ProjectorShell), findsOneWidget);
    });

    testWidgets('Ctrl and Alt combinations are left alone', (tester) async {
      await open(tester, page());
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(steps, isEmpty);
    });

    testWidgets('a dialog above the projector gets the keys, not the projector', (tester) async {
      await open(
        tester,
        ProjectorMode(
          child: Builder(
            builder: (context) => ProjectorShell(
              onStep: steps.add,
              child: UButton(
                key: const ValueKey('dlg'),
                onPressed: () => showUDialog<void>(
                  context: context,
                  builder: (_) => const UDialog(title: Text('t'), content: Text('c')),
                ),
                label: const Text('dlg'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('dlg')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(steps, isEmpty);
    });

    testWidgets('the shortcut hint shows on entry and fades away after a few seconds, taking no room', (tester) async {
      await open(tester, page());
      expect(find.byKey(const ValueKey('projector-hint')), findsOneWidget);
      expect(find.textContaining('PageDown'), findsOneWidget);
      expect(find.textContaining('Esc'), findsOneWidget);
      final before = tester.getRect(find.byKey(const ValueKey('projector-close')));
      await tester.pump(ProjectorShell.hintDuration + const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('projector-hint')), findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('projector-close'))), before, reason: 'the hint is an overlay');
    });

    testWidgets('on a phone the hint is below the page, never over it', (tester) async {
      await open(tester, page(), size: const Size(360, 740));
      final child = tester.widget<ProjectorShell>(find.byType(ProjectorShell)).child;
      expect(
        tester.getRect(find.byWidget(child)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('projector-hint'))).top),
      );
    });

    testWidgets('a used key dismisses the hint early', (tester) async {
      await open(tester, page());
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.byKey(const ValueKey('projector-hint')), findsNothing);
    });

    testWidgets('the pointer hides after 3 seconds at rest and returns when it moves', (tester) async {
      await open(tester, page());
      final outer = find.ancestor(of: find.byType(UPage), matching: find.byType(MouseRegion)).first;
      MouseCursor current() => tester.widget<MouseRegion>(outer).cursor;
      expect(current(), MouseCursor.defer);
      await tester.pump(ProjectorShell.cursorIdle + const Duration(milliseconds: 100));
      expect(current(), SystemMouseCursors.none);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(10, 10));
      await mouse.moveTo(const Offset(200, 200));
      await tester.pump();
      expect(current(), MouseCursor.defer);
      await mouse.removePointer();
    });
  });
}
