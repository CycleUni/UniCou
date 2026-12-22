import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'roster_test.dart' show member, rosterRoutes;

/// Mirrors the server: move [body]'s user after `after_user_id` and renumber 1…n.
Map<String, dynamic> applyMove(List<String> order, Map<String, dynamic> body) {
  final uid = body['user_id'] as String;
  final after = body['after_user_id'] as String?;
  order
    ..remove(uid)
    ..insert(after == null ? 0 : order.indexOf(after) + 1, uid);
  return {
    'students': [
      for (var i = 0; i < order.length; i++) {'user_id': order[i], 'seat_no': i + 1},
    ],
  };
}

List<String> shownOrder(WidgetTester tester) => [
  for (final e in tester.widgetList<UObjectRow>(
    find.descendant(of: find.byKey(const ValueKey('seat-list')), matching: find.byType(UObjectRow)),
  ))
    (e.title as Text).data!,
];

void main() {
  testWidgets('compact: up/down moves one student after another and shows the new seat numbers', (tester) async {
    final order = ['u1', 'u2', 'u3'];
    final bodies = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...rosterRoutes([for (var i = 1; i <= 3; i++) member(i)]),
      'POST /courses/c1/members/reorder': (o) async {
        bodies.add(bodyOf(o));
        return json(applyMove(order, bodyOf(o)));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reorder-seats')));
    await tester.pumpAndSettle();
    expect(find.text('拖曳或使用箭頭調整順序，座號會自動重新編排'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-member')), findsNothing);
    expect(tester.widget<UIconButton>(find.byKey(const ValueKey('seat-up-u1'))).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('seat-down-u1')));
    await tester.pumpAndSettle();
    expect(bodies.last, {'user_id': 'u1', 'after_user_id': 'u2'});
    expect(shownOrder(tester), ['學生2', '學生1', '學生3']);

    await tester.tap(find.byKey(const ValueKey('seat-up-u3')));
    await tester.pumpAndSettle();
    expect(bodies.last, {'user_id': 'u3', 'after_user_id': 'u2'});

    await tester.tap(find.byKey(const ValueKey('seat-up-u3')));
    await tester.pumpAndSettle();
    expect(bodies.last, {'user_id': 'u3', 'after_user_id': null});
    expect(shownOrder(tester), ['學生3', '學生2', '學生1']);

    await tester.tap(find.byKey(const ValueKey('reorder-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seat-list')), findsNothing);
    expect(find.byKey(const ValueKey('add-member')), findsOneWidget);
  });

  testWidgets('wide: dragging a row by its handle sends the move', (tester) async {
    final order = ['u1', 'u2', 'u3'];
    final bodies = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...rosterRoutes([for (var i = 1; i <= 3; i++) member(i)]),
      'POST /courses/c1/members/reorder': (o) async {
        bodies.add(bodyOf(o));
        return json(applyMove(order, bodyOf(o)));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reorder-seats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seat-down-u1')), findsNothing);

    final handle = find.descendant(of: find.byKey(const ValueKey('seat-row-u3')), matching: find.byIcon(AppIcons.gripHorizontal));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(bodies.single, {'user_id': 'u3', 'after_user_id': null});
    expect(shownOrder(tester), ['學生3', '學生1', '學生2']);
  });

  testWidgets('a failed move puts the list back and says why', (tester) async {
    final api = await signedInApi({
      ...rosterRoutes([for (var i = 1; i <= 3; i++) member(i)]),
      'POST /courses/c1/members/reorder': (o) async => FakeResponse.error(403, 'common.errForbidden'),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.byKey(const ValueKey('roster-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reorder-seats')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('seat-down-u1')));
    await tester.pumpAndSettle();
    expect(shownOrder(tester), ['學生1', '學生2', '學生3']);
    expect(find.text('沒有權限執行此操作。'), findsOneWidget);
  });
}
