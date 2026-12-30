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

  for (final text in [1.0, 2.0]) {
    testWidgets('a pane of any width: the menu never has a row of its own, no button is cut (text $text)', (tester) async {
      for (var width = 240.0; width <= 760; width += 20) {
        await pumpApp(
          tester,
          UPage(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(key: const ValueKey('pane'), width: width, child: bar()),
            ),
          ),
          size: const Size(840, 1200),
          textScale: text,
        );
        expect(tester.takeException(), isNull, reason: '$width');
        final menu = tester.getRect(find.byKey(const ValueKey('more')));
        final buttons = [
          for (final k in ['main', 'One', 'Two']) tester.getRect(find.byKey(ValueKey(k))),
        ];
        expect(buttons.any((b) => b.top < menu.center.dy && menu.center.dy < b.bottom), isTrue, reason: '$width');
        for (final b in [...buttons, menu]) {
          expect(b.right, lessThanOrEqualTo(width - 15), reason: '$width');
        }
      }
    });
  }

  testWidgets('a narrow pane: the buttons fill it, equally wide side by side or under each other', (tester) async {
    Future<(Rect, Rect)> pair(String a, String b) async {
      await pumpApp(
        tester,
        UPage(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 280, child: ActionBar.of(actions: [action(a), action(b)])),
          ),
        ),
        size: const Size(700, 800),
      );
      return (tester.getRect(find.byKey(ValueKey(a))), tester.getRect(find.byKey(ValueKey(b))));
    }

    final (one, two) = await pair('One', 'Two');
    expect([one.width, two.width, two.top], [120, 120, one.top]);
    final (long, short) = await pair('A rather long label', 'Two');
    expect([long.width, short.width], [248, 248]);
    expect(short.top, long.bottom + 8);
  });

  testWidgets('a wide window: no single button is left over in the last row', (tester) async {
    for (var width = 420.0; width <= 760; width += 20) {
      await pumpApp(
        tester,
        UPage(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ActionBar.of(
                inline: 5,
                actions: [
                  for (final n in ['A', 'B', 'C', 'D', 'E']) action('$n long enough'),
                ],
              ),
            ),
          ),
        ),
        size: const Size(840, 900),
      );
      final rows = <double, int>{};
      for (final n in ['A', 'B', 'C', 'D', 'E']) {
        rows.update(tester.getRect(find.byKey(ValueKey('$n long enough'))).top, (c) => c + 1, ifAbsent: () => 1);
      }
      expect(rows.length == 1 || rows.values.last > 1 || rows.values.every((c) => c <= 2), isTrue, reason: '$width $rows');
    }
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
