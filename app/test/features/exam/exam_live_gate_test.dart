import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show liveExam, studentApi;

/// An exam opened from the course's live page goes through the same exam-security gate as from the activity list
/// (docs/05-seb-api.md §7): the "use SEB" screen instead of the paper while the request does not come from SEB.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Map<String, Object?> status({required bool required, bool satisfied = false}) => {
    'mode': required ? 'required' : 'off',
    'required': required,
    'exempt': false,
    'satisfied': satisfied,
    'methods': {'seb': required, 'take_a_test': false},
    'browser_checks': {'enabled': false},
  };

  testWidgets('live page: an exam that requires SEB shows the SEB screen, not the paper', (tester) async {
    final api = await studentApi({'GET /activities/q1/seb/status': (o) async => json(status(required: true))});
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seb-required')), findsOneWidget);
    expect(api.calls('GET', '/activities/q1/seb/status'), isNotEmpty);
  });

  testWidgets('live page: an exam without exam security shows the paper', (tester) async {
    final api = await studentApi({'GET /activities/q1/seb/status': (o) async => json(status(required: false))});
    await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seb-required')), findsNothing);
  });
}
