// The pages of the phone's bottom bar scroll on behind it, and their last item still comes out above it: every one of them, on
// the demo's data, with a home indicator below.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/shared/ui/ui.dart';

const _screen = Size(390, 700);
const _homeIndicator = 34.0;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final as in ['teacher', 'student']) {
    testWidgets('$as: every page reaches the bottom of the screen and ends above the bar', (tester) async {
      tester.view
        ..physicalSize = _screen
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 47, bottom: _homeIndicator)
        ..viewPadding = const FakeViewPadding(top: 47, bottom: _homeIndicator);
      addTearDown(tester.view.reset);
      final query = {'lang': 'zh', 'as': as};
      late Widget app;
      await tester.runAsync(() async => app = await demoApp(demoBackendFor(query), query: query));
      await tester.pumpWidget(app);
      Future<void> settle() async {
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      final router = ProviderScope.containerOf(tester.element(find.byType(UniCouApp))).read(routerProvider);
      for (final page in [
        '/home',
        '/courses',
        '/courses/archived',
        '/courses/join',
        '/questions?tab=review',
        '/questions?tab=sets',
        '/timetable',
      ]) {
        router.go(page);
        await settle();
        final capsule = _screen.height - UNavBar.bottomGap(tester.element(find.byType(UNavBar))) - UNavBar.height;
        expect(tester.getRect(find.byType(UNavBar)).bottom, _screen.height, reason: page);
        final lists = find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
        // The page's own list: the tallest on screen.
        final list = [for (final e in lists.hitTestable().evaluate()) find.byElementPredicate((x) => x == e)]
          ..sort((a, b) => tester.getSize(b).height.compareTo(tester.getSize(a).height));
        expect(list, isNotEmpty, reason: page);
        // Behind the bar, and behind a notice that floats above it.
        final notice = find.descendant(of: find.byType(UNoticeDock), matching: find.byType(UNotice)).hitTestable();
        final noticed = notice.evaluate().isNotEmpty;
        if (noticed) {
          expect(tester.getRect(notice.first).bottom, lessThanOrEqualTo(capsule), reason: '$page: the notice is above the bar');
        }
        final clear = noticed ? tester.getRect(notice.first).top : capsule;
        if (page != '/courses/join') {
          expect(tester.getRect(list.first).bottom, _screen.height, reason: '$page is cut off above the bar');
        }
        // A list builds its end as it comes near: more than one jump.
        final position = tester.state<ScrollableState>(list.first).position;
        for (var i = 0; i < 5; i++) {
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
        }
        final texts = find.descendant(of: list.first, matching: find.byType(RichText)).evaluate();
        expect(texts, isNotEmpty, reason: page);
        for (final e in texts) {
          final box = e.renderObject! as RenderBox;
          final end = box.localToGlobal(Offset(0, box.size.height)).dy;
          expect(
            end,
            lessThanOrEqualTo(clear),
            reason: '$page: "${(e.widget as RichText).text.toPlainText()}" ends under the bar or the notice',
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  // iPhone, iPad, a home button; Android's gesture bar and its three buttons.
  for (final (platform, inset, gap) in [
    (TargetPlatform.iOS, 34.0, 22.0),
    (TargetPlatform.iOS, 20.0, 16.0),
    (TargetPlatform.iOS, 0.0, 12.0),
    (TargetPlatform.android, 24.0, 36.0),
    (TargetPlatform.android, 48.0, 60.0),
  ]) {
    testWidgets('${platform.name} with $inset at the bottom: the capsule is $gap above the edge', (tester) async {
      tester.view
        ..physicalSize = _screen
        ..devicePixelRatio = 1
        ..padding = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light().copyWith(platform: platform),
          home: Align(
            alignment: Alignment.bottomCenter,
            child: UNavBar(
              destinations: const [
                AdaptiveDestination(icon: AppIcons.house, label: 'a'),
                AdaptiveDestination(icon: AppIcons.users, label: 'b'),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      );
      final capsule = find.descendant(of: find.byType(UNavBar), matching: find.byType(DecoratedBox)).first;
      expect(tester.getRect(capsule).bottom, _screen.height - gap);
    });
  }
}
