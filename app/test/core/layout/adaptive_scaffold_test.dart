@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/layout/list_detail.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

Widget scaffold() => AdaptiveScaffold(
  title: const Text('微積分'),
  selectedIndex: 1,
  onDestinationSelected: (_) {},
  destinations: const [
    AdaptiveDestination(icon: AppIcons.fileQuestionMark, label: '題目'),
    AdaptiveDestination(icon: AppIcons.userCheck, label: '點名'),
    AdaptiveDestination(icon: AppIcons.users, label: '名單'),
  ],
  body: ListDetail(
    list: ListView(children: [for (var i = 1; i <= 5; i++) URow(title: Text('點名單 $i'))]),
    detail: null,
    placeholder: const Center(child: Text('選擇一張點名單')),
  ),
);

void main() {
  testWidgets('navigation follows the window size', (tester) async {
    await pumpApp(tester, scaffold(), size: const Size(390, 844));
    expect(find.byType(UNavBar), findsOneWidget);
    await pumpApp(tester, scaffold(), size: const Size(800, 1024));
    expect(find.byType(URail), findsOneWidget);
    await pumpApp(tester, scaffold(), size: const Size(1000, 800));
    expect(tester.widget<URail>(find.byType(URail)).extended, isTrue);
    expect(find.text('選擇一張點名單'), findsOneWidget); // list-detail from expanded
    await pumpApp(tester, scaffold(), size: const Size(1280, 800));
    expect(find.byType(DesktopSidebar), findsOneWidget);
  });

  testWidgets('a page has all the room beside the navigation, however wide the window', (tester) async {
    for (final width in [1200.0, 1920.0, 3440.0]) {
      const body = ValueKey('body');
      await pumpApp(
        tester,
        AdaptiveScaffold(
          title: const Text('微積分'),
          selectedIndex: 0,
          onDestinationSelected: (_) {},
          destinations: const [
            AdaptiveDestination(icon: AppIcons.fileQuestionMark, label: '題目'),
            AdaptiveDestination(icon: AppIcons.users, label: '名單'),
          ],
          body: const SizedBox.expand(key: body),
        ),
        size: Size(width, 1080),
      );
      final page = tester.getRect(find.byKey(body));
      expect(page.left, closeTo(DesktopSidebar.width, 2), reason: '$width');
      expect(page.right, width);
    }
  });

  for (final MapEntry(key: name, value: width) in goldenWidths.entries) {
    testWidgets('golden: $name', (tester) async {
      await pumpApp(tester, scaffold(), size: Size(width, 800));
      await expectLater(find.byType(AdaptiveScaffold), matchesGoldenFile('goldens/adaptive_scaffold_$name.png'));
    });
  }

  testWidgets('golden: compact at 200% text', (tester) async {
    await pumpApp(tester, scaffold(), size: const Size(390, 844), textScale: 2);
    expect(tester.takeException(), isNull); // no overflow at 200 %
    await expectLater(find.byType(AdaptiveScaffold), matchesGoldenFile('goldens/adaptive_scaffold_compact_200.png'));
  });

  testWidgets('projector mode enlarges text and targets', (tester) async {
    await pumpApp(
      tester,
      ProjectorMode(
        child: Builder(
          builder: (context) => Text(
            'x',
            key: const Key('t'),
            style: TextStyle(fontSize: MediaQuery.textScalerOf(context).scale(10)),
          ),
        ),
      ),
      // The scale follows the screen size (projector_scale.dart): ×1.6 at 720p.
      size: const Size(1280, 720),
    );
    expect(tester.widget<Text>(find.byKey(const Key('t'))).style?.fontSize, closeTo(16, 0.01));
    expect(AppTheme.projector().filledButtonTheme.style?.minimumSize?.resolve({})?.height, AppTheme.projectorMinTarget);
  });
}
