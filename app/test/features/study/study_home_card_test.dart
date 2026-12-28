import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the review card on Home is open at first, folds from the title line, and stays folded on this device', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/home': (o) async => json({
        ...homeJson(),
        'study': {
          'review': {'due_count': 2, 'scheduled_count': 1, 'learned_count': 0},
        },
      }),
    });
    final card = find.byKey(const ValueKey('home-study'));
    final arrow = find.byKey(const ValueKey('home-study-fold'));
    var c = await bootApp(tester, api);
    expect(card, findsOneWidget);
    // On the title's line, in the same place whether the card is open or not.
    final place = tester.getRect(arrow);
    expect(place.center.dy, closeTo(tester.getCenter(find.text('今天')).dy, 6));

    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(tester.getRect(arrow), place);
    // The arrow has no words of its own: a screen reader gets them from here.
    expect(tester.getSemantics(arrow).getSemanticsData().tooltip, '錯題複習（2）');
    expect(currentPath(c), '/home', reason: 'folding does not open the review page');

    await tester.pumpWidget(const SizedBox());
    c = await bootApp(tester, api);
    expect(card, findsNothing);
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(currentPath(c), '/questions?tab=review');
  });
}
