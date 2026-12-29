import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/submitted_receipt.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

void main() {
  testWidgets('answered: said once on the page; the question opens again with the written answer as read-only text', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'live', 'phase': 'open', 'run_no': 1, 'results': const <Object>[]}),
      'POST /activities/q1/responses': (o) async => json({
        'response_id': 'r1',
        'rev': 1,
        'accepted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
        'ends_at': null,
        'revise_allowed': false,
      }),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api, activities: [liveActivity(type: 'text')]);
    await tester.enterText(find.byKey(const ValueKey('answer-text')), '很有收穫');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-prompt')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('show-question')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-prompt')), findsOneWidget);
    expect(find.byType(UTextField), findsNothing);
    expect(find.descendant(of: find.byType(ReadOnlyAnswer), matching: find.text('很有收穫')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hide-question')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
