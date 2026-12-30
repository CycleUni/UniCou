import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/push/push_service.dart';

import '../../helpers/fake_api.dart';

Map<String, Object?> question({bool withKey = false}) => {
  'item_id': 'i1',
  'activity_id': 'a1',
  'activity_title': '小考一',
  'course_id': 'c1',
  'course_title': '普通物理',
  'type': 'single',
  'prompt': '重力加速度大約是多少？',
  'media_file_id': null,
  'reason': 'wrong',
  'due_at': 0,
  if (withKey) 'my_option_ids': ['o1'],
  'options': [
    {'id': 'o1', 'label': '8.9', 'media_file_id': null, if (withKey) 'is_correct': false},
    {'id': 'o2', 'label': '9.8', 'media_file_id': null, if (withKey) 'is_correct': true},
  ],
};

void main() {
  testWidgets('reviews a due question, shows the answer and the next date, and turns the reminder on', (tester) async {
    final sent = <Map<String, dynamic>>[];
    var reminder = {'enabled': false, 'hour': 19};
    final deleted = <String>[];
    final api = await signedInApi({
      'GET /me/review/queue': (o) async => json({
        'due_count': sent.isEmpty ? 1 : 0,
        'scheduled_count': sent.isEmpty ? 0 : 1,
        'learned_count': 0,
        'next_due_at': sent.isEmpty ? null : 86400000,
        'items': sent.isEmpty ? [question()] : <Object>[],
      }),
      'GET /me/review/book': (o) async => json({
        'total': 1,
        'items': [question(withKey: true)],
      }),
      'POST /me/review/items/i1': (o) async {
        sent.add(bodyOf(o));
        return json({
          'correct': true,
          'correct_option_ids': ['o2'],
          'step': 1,
          'due_at': 86400000,
          'learned': false,
        });
      },
      'GET /me/study-plan': (o) async => json({
        'reminder': reminder,
        'events': [
          {'id': 'e1', 'kind': 'exam', 'title': '普物期中', 'course_title': null, 'at': 4000000000000, 'days_left': 7},
        ],
        'sessions': <Object>[],
      }),
      'DELETE /me/study-exams/e1': (o) async {
        deleted.add('e1');
        return const FakeResponse(204);
      },
      'PUT /me/study-reminder': (o) async {
        reminder = {...reminder, ...bodyOf(o).cast<String, Object>()};
        return json(reminder);
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/study');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('study-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('9.8'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('review-submit')));
    await tester.pumpAndSettle();
    expect(sent.single['options'], ['o2']);
    expect(find.byKey(const ValueKey('review-feedback')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-start')), findsNothing);

    final event = find.byKey(const ValueKey('study-event-e1'));
    expect(find.descendant(of: event, matching: find.text('普物期中')), findsOneWidget);
    expect(find.descendant(of: event, matching: find.text('還有 7 天')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('study-remove-e1')));
    await tester.tap(find.byKey(const ValueKey('study-remove-e1')));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty); // asked first
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(deleted, ['e1']);

    await tester.ensureVisible(find.byKey(const ValueKey('study-reminder')));
    await tester.tap(find.byKey(const ValueKey('study-reminder')));
    await tester.pumpAndSettle();
    expect(reminder['enabled'], true);
    expect(find.byKey(const ValueKey('study-reminder-hour')), findsOneWidget);
  });

  test('the reminder push opens the review page', () {
    expect(pushRoute(const PushMessage(data: {'route': '/study'})), '/study');
    expect(pushRoute(const PushMessage(data: {'route': '/study/../me'})), isNull);
  });
}
