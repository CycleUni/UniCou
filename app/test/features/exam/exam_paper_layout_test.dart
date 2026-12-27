import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';
import 'package:unicou_app/shared/widgets/submitted_receipt.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

/// Forty short-answer items: far taller than the screen.
final _long = [for (var i = 1; i <= 40; i++) examItem('i$i', type: 'text', prompt: '第 $i 題', withKey: false)];

Future<FakeApi> _api({Map<String, Object?>? submission, List<Map<String, Object?>> results = const [], int? endsAt}) => signedInApi({
  ...activityRoutes(role: 'student'),
  'GET /activities/q1': (o) async =>
      json(examJson(student: true, items: _long, endsAt: endsAt ?? _now + 600000, mySubmission: submission ?? submissionJson())),
  'GET /activities/q1/my-response': (o) async => json({
    'source': 'live',
    'phase': 'open',
    'run_no': 1,
    'answer_mode': 'individual',
    'submission': submission ?? submissionJson(),
    'results': results,
  }),
}, me: meJson(id: 's1', role: 'student'));

Future<void> _open(WidgetTester tester, FakeApi api, {int? endsAt}) async {
  await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(390, 844));
  await connectLive(
    tester,
    api,
    activities: [
      liveActivity(kind: 'exam', endsAt: endsAt ?? _now + 600000, items: [for (final i in _long) i]),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the countdown and answered x / y stay in view while the paper scrolls; the paper starts at the top', (tester) async {
    await _open(tester, await _api());
    final paperTop = tester.getTopLeft(find.byKey(const ValueKey('exam-chip'))).dy;
    expect(paperTop, lessThan(250)); // top-aligned, not centred in the window
    expect(find.text('題目一覽 0/40'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('exam-text')), '第一題的答案');
    await tester.pump();
    expect(find.text('題目一覽 1/40'), findsOneWidget);

    final countdown = find.byType(Countdown);
    final before = tester.getTopLeft(countdown).dy;
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(countdown).dy, closeTo(before, 8)); // the page head above may settle by a few px
    expect(tester.getTopLeft(find.text('題目一覽 1/40')).dy, greaterThanOrEqualTo(0));
    expect(find.descendant(of: find.byType(SingleChildScrollView).last, matching: countdown), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('in the last five minutes the countdown turns brick', (tester) async {
    final endsAt = _now + 240000;
    await _open(tester, await _api(endsAt: endsAt), endsAt: endsAt);
    final digits = tester.widget<Text>(find.byKey(const ValueKey('countdown')));
    final c = tester.element(find.byType(Countdown)).appColors;
    expect(digits.style?.color, c.brick);
    // Not colour alone: an icon and words come with it.
    expect(find.byKey(const ValueKey('countdown-urgent-icon')), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown-urgent-label')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('handed in: a receipt at the top, answers shown as read-only text, no countdown bar', (tester) async {
    final api = await _api(
      submission: submissionJson(status: 'submitted', submittedAt: DateTime.utc(2026, 11, 22, 2, 5).millisecondsSinceEpoch),
      results: [
        {
          'response_id': 'r1',
          'item_id': 'i1',
          'answer': {'text': '我交出的答案'},
          'rev': 1,
          'submitted_at': _now,
        },
      ],
    );
    await _open(tester, api);
    final receipt = find.byKey(const ValueKey('submitted-receipt'));
    expect(receipt, findsOneWidget);
    expect(find.descendant(of: receipt, matching: find.text('已交卷')), findsOneWidget);
    expect(find.descendant(of: receipt, matching: find.text('10:05:00')), findsOneWidget);
    expect(tester.getTopLeft(receipt).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('exam-item-0'))).dy));
    expect(find.byType(UTextField), findsNothing);
    expect(find.descendant(of: find.byType(ReadOnlyAnswer).first, matching: find.text('我交出的答案')), findsOneWidget);
    expect(find.byType(Countdown), findsNothing);
    expect(find.byKey(const ValueKey('exam-answered-count')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
