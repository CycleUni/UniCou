import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/paper/rule_divider.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/action_bar.dart';

import '../../helpers/pump.dart';

void main() {
  final ran = <String>[];
  setUp(ran.clear);

  PageAction action(String name, {String? section, bool destructive = false, bool enabled = true}) => PageAction(
    key: ValueKey(name),
    label: name,
    icon: AppIcons.copy,
    section: section,
    destructive: destructive,
    onPressed: enabled ? () => ran.add(name) : null,
  );

  ActionBar bar() => ActionBar.of(
    moreKey: const ValueKey('more'),
    primary: UButton(key: const ValueKey('main'), onPressed: () {}, label: const Text('Main')),
    actions: [
      action('Delete', destructive: true),
      action('One'),
      action('Two'),
      action('Again', section: 'Answers'),
      action('Copy', section: 'Manage'),
      action('Times', section: 'Answers', enabled: false),
    ],
  );

  testWidgets('phone, page with a head: the menu is at the end of the head and leaves with the bar', (tester) async {
    await pumpApp(tester, UPage(title: const Text('Page'), body: bar()));
    await tester.pump();
    expect(tester.getSize(find.byKey(const ValueKey('main'))).width, 390 - 32);
    final menu = find.byKey(const ValueKey('more'));
    expect(find.descendant(of: find.byType(UTopBar), matching: menu), findsOneWidget);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Again'));
    await tester.pumpAndSettle();
    expect(ran, ['Again']);
    await pumpApp(tester, const UPage(title: Text('Page'), body: SizedBox()));
    await tester.pump();
    expect(menu, findsNothing);
  });

  testWidgets('the menu stays in the head when its bar has scrolled away', (tester) async {
    await pumpApp(
      tester,
      UPage(
        title: const Text('Page'),
        body: ListView(
          children: [
            bar(),
            for (var i = 0; i < 60; i++) SizedBox(height: 100, child: Text('row $i')),
          ],
        ),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('main')), findsNothing);
    expect(find.byKey(const ValueKey('more')).hitTestable(), findsOneWidget);
  });

  testWidgets('phone: buttons too long for the row slide on to the edge of the screen', (tester) async {
    await pumpApp(
      tester,
      UPage(
        title: const Text('Page'),
        body: ListView(
          children: [
            ActionBar.of(
              moreKey: const ValueKey('more'),
              actions: [action('A rather long label here'), action('Another long label here'), action('Third')],
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    final row = find.descendant(of: find.byType(UFitRow), matching: find.byType(SingleChildScrollView));
    expect(tester.widget<SingleChildScrollView>(row).clipBehavior, Clip.none);
    expect(tester.getRect(row).right, 390 - 16);
    expect(find.descendant(of: find.byType(ActionBar), matching: find.byKey(const ValueKey('more'))), findsNothing);
  });

  testWidgets('phone: the main action takes the row, the others share the next one equally', (tester) async {
    await pumpApp(tester, UPage(body: bar()));
    expect(tester.getSize(find.byKey(const ValueKey('main'))).width, 390 - 32 - 8 - 48);
    expect(tester.getSize(find.byKey(const ValueKey('One'))).width, (390 - 32 - 8) / 2);
    expect(tester.getSize(find.byKey(const ValueKey('Two'))).width, (390 - 32 - 8) / 2);
    expect(tester.getCenter(find.byKey(const ValueKey('more'))).dy, tester.getCenter(find.byKey(const ValueKey('main'))).dy);
  });

  testWidgets('the menu: entries stand under their headings, the destructive one last behind a rule', (tester) async {
    await pumpApp(tester, UPage(body: bar()));
    await tester.tap(find.byKey(const ValueKey('more')));
    await tester.pumpAndSettle();
    double y(Finder f) => tester.getTopLeft(f).dy;
    final order = [
      y(find.text('Answers')),
      y(find.text('Again')),
      y(find.text('Times')),
      y(find.text('Manage')),
      y(find.text('Copy')),
      y(find.byType(RuleDivider)),
      y(find.text('Delete')),
    ];
    expect(order, [...order]..sort());
    await tester.tap(find.text('Times'));
    await tester.pumpAndSettle();
    expect(ran, isEmpty);
    await tester.tap(find.text('Again'));
    await tester.pumpAndSettle();
    expect(ran, ['Again']);
  });

  testWidgets('nothing to do: nothing is drawn, not even the padding', (tester) async {
    await pumpApp(
      tester,
      UPage(
        body: Column(children: [ActionBar.of(actions: const [])]),
      ),
    );
    expect(tester.getSize(find.byType(ActionBar)), Size.zero);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a group names its controls and fits a phone at ${scale}x text', (tester) async {
      await pumpApp(
        tester,
        UPage(
          body: ActionGroup(
            label: 'Answering',
            children: [for (var i = 0; i < 4; i++) UButton.secondary(onPressed: () {}, label: Text('Button $i'))],
          ),
        ),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Answering'), findsOneWidget);
    });
  }

  testWidgets('a button with a menu names what is in it', (tester) async {
    String? picked;
    await pumpApp(
      tester,
      UPage(
        body: UButtonMenu<String>(
          key: const ValueKey('export'),
          label: 'Export',
          icon: AppIcons.download,
          onSelected: (v) => picked = v,
          items: const [
            UMenuItem(value: 'a', label: 'Results'),
            UMenuItem(value: 'b', label: 'Scores'),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('export')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scores'));
    await tester.pumpAndSettle();
    expect(picked, 'b');
  });
}
