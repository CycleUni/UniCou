import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';

Future<void> _pumpBar(WidgetTester tester, Widget child, {required Size size, ThemeData? theme}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('UTopBar at 1280 px: folded title stays left-aligned at the same start edge as the big title', (tester) async {
    final collapse = ValueNotifier<double>(0);
    addTearDown(collapse.dispose);

    // Without leading (top-level page).
    await _pumpBar(
      tester,
      UTopBar(title: const Text('我的課程'), large: true, collapse: collapse),
      size: const Size(1280, 800),
    );
    final openTopLevelDx = tester.getTopLeft(find.text('我的課程')).dx;
    expect(tester.getSemantics(find.text('我的課程')).flagsCollection.isHeader, isTrue);

    collapse.value = 1;
    await tester.pump();
    final foldedTopLevelDx = tester.getTopLeft(find.text('我的課程')).dx;
    expect(foldedTopLevelDx, closeTo(openTopLevelDx, 0.01));
    expect(tester.getSemantics(find.text('我的課程')).flagsCollection.isHeader, isTrue);

    // With leading back button and actions (course page).
    collapse.value = 0;
    await _pumpBar(
      tester,
      UTopBar(
        title: const Text('微積分'),
        leading: const UBackButton(),
        actions: [UIconButton(icon: AppIcons.plus, onPressed: () {}, tooltip: '新增')],
        large: true,
        collapse: collapse,
      ),
      size: const Size(1280, 800),
    );
    final openCourseDx = tester.getTopLeft(find.text('微積分')).dx;
    expect(find.byType(UBackButton), findsOneWidget, reason: 'one back button, also while the head is open');

    collapse.value = 0.6;
    await tester.pump();
    expect(tester.takeException(), isNull);

    collapse.value = 1;
    await tester.pump();
    final foldedCourseDx = tester.getTopLeft(find.text('微積分')).dx;
    expect(foldedCourseDx, closeTo(openCourseDx, 0.01));
    expect(tester.getSemantics(find.text('微積分')).flagsCollection.isHeader, isTrue);
  });

  testWidgets('UTopBar at 390 px: folded title is centred while open title starts on the left', (tester) async {
    final collapse = ValueNotifier<double>(0);
    addTearDown(collapse.dispose);

    await _pumpBar(
      tester,
      UTopBar(
        title: const Text('微積分'),
        leading: const UBackButton(),
        actions: [UIconButton(icon: AppIcons.plus, onPressed: () {}, tooltip: '新增')],
        large: true,
        collapse: collapse,
      ),
      size: const Size(390, 844),
    );
    final openDx = tester.getTopLeft(find.text('微積分')).dx;

    collapse.value = 1;
    await tester.pump();
    final foldedCenterDx = tester.getCenter(find.text('微積分')).dx;
    expect(foldedCenterDx, closeTo(195, 2));
    expect(tester.getTopLeft(find.text('微積分')).dx, greaterThan(openDx));
    expect(tester.getSemantics(find.text('微積分')).flagsCollection.isHeader, isTrue);
  });

  testWidgets('UTopBar in projector mode at 1280 px keeps folded start edge and does not overflow', (tester) async {
    final collapse = ValueNotifier<double>(0);
    addTearDown(collapse.dispose);

    await _pumpBar(
      tester,
      ProjectorMode(
        child: UTopBar(
          title: const Text('微積分'),
          leading: const UBackButton(),
          actions: [UIconButton(icon: AppIcons.plus, onPressed: () {}, tooltip: '新增')],
          large: true,
          collapse: collapse,
        ),
      ),
      size: const Size(1280, 720),
    );
    final openDx = tester.getTopLeft(find.text('微積分')).dx;

    collapse.value = 1;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('微積分')).dx, closeTo(openDx, 0.01));
    expect(tester.getSemantics(find.text('微積分')).flagsCollection.isHeader, isTrue);
  });

  testWidgets('UPage scroll folds title left-aligned at 1280 px and centred at 390 px', (tester) async {
    Widget page() => MaterialApp(
      theme: AppTheme.light(),
      home: UPage(
        title: const Text('微積分'),
        leading: const UBackButton(),
        body: ListView.builder(itemCount: 40, itemBuilder: (_, i) => SizedBox(height: 60, child: Text('Row $i'))),
      ),
    );

    tester.view.physicalSize = const Size(1280, 800) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(page());
    await tester.pump();
    final openWideDx = tester.getTopLeft(find.text('微積分')).dx;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('微積分')).dx, closeTo(openWideDx, 0.01));

    tester.view.physicalSize = const Size(390, 844) * tester.view.devicePixelRatio;
    await tester.pumpWidget(page());
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('微積分')).dx, closeTo(195, 2));
  });
}
