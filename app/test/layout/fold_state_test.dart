// Folding, unfolding, rotating and resizing in the middle of something loses nothing (SDD §22.84): the demo App on the
// sizes the devices report, one task at a time.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../helpers/fold.dart';
import '../helpers/pump.dart';

const _course = '/courses/01a28bda-6bdf-7366-b486-75cb911f5b38';
const _ipadUpright = Size(834, 1194);
const _ipadSideways = Size(1194, 834);
const _ipadThird = Size(375, 1194);

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late GoRouter router;

  Future<void> frames(WidgetTester tester, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> resize(WidgetTester tester, Size size, {bool half = false, bool tabletop = false}) async {
    tester.view
      ..physicalSize = size
      ..displayFeatures = [if (half || tabletop) halfOpenFold(size, tabletop: tabletop)];
    await frames(tester);
  }

  Future<void> boot(WidgetTester tester, String page, {Size size = foldClosed, String as = 'teacher'}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    late Widget app;
    await tester.runAsync(() async => app = await demoApp(demoBackendFor({'as': as}), query: const {'banner': '0'}));
    await tester.pumpWidget(app);
    await frames(tester, 15);
    router = ProviderScope.containerOf(tester.element(find.byType(UniCouApp))).read(routerProvider)..go(page);
    await frames(tester, 15);
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 11));
  }

  EditableText field(WidgetTester tester, Finder within) =>
      tester.widget<EditableText>(find.descendant(of: within, matching: find.byType(EditableText)));

  /// Through every posture and back; [check] after each.
  Future<void> fold(WidgetTester tester, void Function() check) async {
    for (final (size, half) in [
      (foldOpen, false),
      (foldOpen, true),
      (foldClosed, false),
      (const Size(970, 443), false),
      (foldClosed, false),
    ]) {
      await resize(tester, size, half: half);
      check();
    }
  }

  for (final (page, box) in [('$_course/activities', 'bank-search'), ('$_course/roster', 'roster-search')]) {
    testWidgets('$box: the text, the focus and the keyboard stay', (tester) async {
      await boot(tester, page);
      await tester.enterText(_key(box), '4');
      await frames(tester);
      await fold(tester, () {
        final f = field(tester, _key(box));
        expect(f.controller.text, '4');
        expect(f.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      });
      await close(tester);
    });
  }

  testWidgets('an announcement opened beside the list is still open on a folded phone, with a way back', (tester) async {
    await boot(tester, '$_course/announcements', size: foldOpen);
    await tester.tap(find.byType(UObjectRow).first);
    await frames(tester);
    expect(_key('detail-back'), findsNothing);
    final view = find.descendant(of: _key('detail-content'), matching: find.byType(Scrollable));
    final state = tester.state(view.first);

    await resize(tester, foldClosed);
    expect(tester.state(view.first), same(state));
    expect(find.byType(UObjectRow).hitTestable(), findsNothing);

    await resize(tester, foldOpen);
    expect(tester.state(view.first), same(state));

    await resize(tester, foldClosed);
    await tester.tap(_key('detail-back'));
    await frames(tester);
    expect(find.byType(UObjectRow).hitTestable(), findsWidgets);
    expect(_key('detail-back'), findsNothing);

    // The system's back does the same and does not leave the course.
    await resize(tester, foldOpen);
    await tester.tap(find.byType(UObjectRow).first);
    await frames(tester);
    await resize(tester, foldClosed);
    await tester.binding.handlePopRoute();
    await frames(tester);
    expect(find.byType(UObjectRow).hitTestable(), findsWidgets);
    expect(router.routerDelegate.currentConfiguration.uri.path, '$_course/announcements');
    await close(tester);
  });

  testWidgets('a question half edited beside the bank survives folding, and leaving it asks once', (tester) async {
    await boot(tester, '$_course/activities', size: foldOpen);
    await tester.tap(_key('new-activity'));
    await frames(tester);
    await tester.enterText(_key('act-title'), '摺起來也還在');
    await frames(tester);
    await fold(tester, () => expect(field(tester, _key('act-title')).controller.text, '摺起來也還在'));

    await tester.tap(_key('detail-back'));
    await frames(tester);
    expect(find.byType(UDialog), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(UDialog), matching: find.byType(UButton)).last);
    await frames(tester);
    // Whichever button came last: one dialog was all there was.
    expect(find.byType(UDialog), findsNothing);
    await close(tester);
  });

  testWidgets('the system back asks once too', (tester) async {
    await boot(tester, '$_course/activities', size: foldOpen);
    await tester.tap(_key('new-activity'));
    await frames(tester);
    await tester.enterText(_key('act-title'), '草稿');
    await frames(tester);
    await resize(tester, foldClosed);
    await tester.binding.handlePopRoute();
    await frames(tester);
    expect(find.byType(UDialog), findsOneWidget);
    await close(tester);
  });

  for (final (section, from) in [('/me/profile', foldClosed), ('/me/profile', _ipadThird), ('/me', foldOpen)]) {
    testWidgets('$section from ${from.width.toInt()} dp keeps the half-typed name', (tester) async {
      await boot(tester, section, size: from);
      final box = find.byType(EditableText, skipOffstage: false).first;
      await tester.enterText(box, '改到一半');
      final state = tester.state(box);
      for (final size in [foldOpen, _ipadSideways, foldClosed, _ipadUpright, foldClosed, foldOpen]) {
        await resize(tester, size);
        expect(state.mounted, isTrue, reason: '$size');
      }
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, '改到一半');
      await close(tester);
    });
  }

  testWidgets('course settings keep a half-typed place', (tester) async {
    await boot(tester, '$_course/settings');
    final box = find.byType(EditableText, skipOffstage: false).first;
    await tester.ensureVisible(box);
    await tester.enterText(box, '商學大樓 9 樓');
    final state = tester.state<EditableTextState>(box);
    for (final size in [foldOpen, foldClosed, _ipadSideways, _ipadUpright]) {
      await resize(tester, size);
      expect(state.mounted, isTrue, reason: '$size');
      expect(state.widget.controller.text, '商學大樓 9 樓');
    }
    await close(tester);
  });

  testWidgets('home keeps its scroll position', (tester) async {
    await boot(tester, '/home', size: const Size(443, 500));
    final list = find.byType(Scrollable).hitTestable().first;
    await tester.drag(list, const Offset(0, -150));
    await frames(tester);
    final position = tester.state<ScrollableState>(list).position;
    final at = position.pixels;
    expect(at, greaterThan(50));
    await resize(tester, const Size(852, 500));
    await resize(tester, const Size(443, 500));
    expect(position.context.storageContext.mounted, isTrue);
    expect(position.pixels, at);
    await close(tester);
  });

  testWidgets('the live console stays on its item and panels', (tester) async {
    await boot(tester, '$_course/live/01a28be0-0d01-7482-8f78-40a1af27c1b7');
    State console() => tester.state(find.byWidgetPredicate((w) => '${w.runtimeType}' == 'ActivityConsole'));
    final state = console();
    await fold(tester, () => expect(console(), same(state)));
    await close(tester);
  });

  testWidgets('a practice round keeps the ticked option', (tester) async {
    await boot(tester, '/questions/demo-set-midterm/practice', as: 'student');
    bool canCheck() => tester.widget<UButton>(find.widgetWithText(UButton, '核對答案')).onPressed != null;
    expect(canCheck(), isFalse);
    await tester.tap(find.text('價格'));
    await frames(tester);
    await fold(tester, () => expect(canCheck(), isTrue));
    await close(tester);
  });

  testWidgets('a dialog keeps what was typed, on one side of the fold', (tester) async {
    await boot(tester, '$_course/settings', size: foldOpen);
    await tester.ensureVisible(_key('edit-course'));
    await tester.tap(_key('edit-course'));
    await frames(tester);
    final box = find.descendant(of: find.byType(UDialog), matching: find.byType(EditableText)).first;
    await tester.enterText(box, '新的課名');
    await fold(tester, () => expect(tester.widget<EditableText>(box).controller.text, '新的課名'));

    await resize(tester, foldOpen, half: true);
    final frame = find.descendant(of: find.byType(UDialog), matching: find.byType(DecoratedBox)).first;
    expect(tester.getRect(frame).right, lessThanOrEqualTo(426));
    // Standing on a table: the upper half, clear of the keyboard on the lower one.
    await resize(tester, foldOpen, tabletop: true);
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await frames(tester);
    expect(tester.getRect(frame).bottom, lessThanOrEqualTo(442));
    expect(tester.getRect(frame).height, greaterThan(300));
    await close(tester);
  });

  testWidgets('a menu right of the fold opens there, at its button', (tester) async {
    addTearDown(tester.view.resetDisplayFeatures);
    tester.view.displayFeatures = [halfOpenFold(foldOpen)];
    await pumpApp(
      tester,
      Align(
        alignment: const Alignment(0.9, -0.5),
        child: UMenuButton<int>(
          items: const [UMenuItem(value: 1, label: '匯入名單', key: ValueKey('item'))],
          onSelected: (_) {},
        ),
      ),
      size: foldOpen,
    );
    final button = tester.getRect(find.byType(UMenuButton<int>));
    await tester.tap(find.byType(UMenuButton<int>));
    await tester.pumpAndSettle();
    final item = tester.getRect(_key('item'));
    expect(item.left, greaterThanOrEqualTo(426));
    expect(item.right, closeTo(button.right, 8));
    expect(item.top, closeTo(button.bottom, 16));
  });

  testWidgets('two columns only where large text has room beside the rail and the status strip', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await boot(tester, '/home', size: foldOpen);
    for (final (size, scale, two) in [
      (foldOpen, 1.0, true),
      (foldOpen, 2.0, false),
      (duoOpen, 1.0, true),
      (duoOpen, 2.0, false),
      (const Size(960, 600), 1.0, true),
      (const Size(960, 600), 2.0, false),
      (const Size(1280, 800), 1.0, true),
    ]) {
      tester.view.padding = size == duoOpen ? FakeViewPadding(right: duoPadding.right) : FakeViewPadding.zero;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await resize(tester, size);
      expect(_key('home-two-columns'), two ? findsOneWidget : findsNothing, reason: '$size @$scale');
      expect(_key('home-one-column'), two ? findsNothing : findsOneWidget, reason: '$size @$scale');
    }
    await close(tester);
  });
}
