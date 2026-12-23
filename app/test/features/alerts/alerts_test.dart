import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> alertJson({
  String id = 'a1',
  String rule = 'consecutive_absence',
  double value = 3,
  double threshold = 2,
  String status = 'open',
  String? note,
  int? careSentAt,
  int? clearedAt,
  int rev = 0,
}) => {
  'id': id,
  'user_id': 'u2',
  'display_name': '林小明',
  'student_no': 'B2',
  'seat_no': 2,
  'rule': rule,
  'value': value,
  'threshold': threshold,
  'status': status,
  'note': note,
  'triggered_at': DateTime(2026, 11, 30).millisecondsSinceEpoch,
  'checked_at': 1,
  'cleared_at': clearedAt,
  'handled_at': null,
  'handled_by_name': null,
  'care_sent_at': careSentAt,
  'episode': 1,
  'rev': rev,
};

Map<String, Object?> listJson(List<Map<String, Object?>> rows, {int open = 1, int cared = 0, int resolved = 0}) => {
  'results': rows,
  'counts': {'open': open, 'cared': cared, 'resolved': resolved},
};

Map<String, Object?> settingsJson({int rev = 0}) => {
  'enabled': true,
  'consecutive_absence': {'enabled': true, 'count': 2},
  'absence_rate': {'enabled': true, 'percent': 20, 'min_sheets': 3},
  'answer_rate': {'enabled': true, 'recent': 5, 'percent': 50},
  'grade': {'enabled': true, 'below': 60},
  'overdue_homework': {'enabled': true, 'count': 1},
  'department': null,
  'rev': rev,
  'updated_at': null,
};

const _large = Size(1280, 900);

void main() {
  testWidgets('staff: open alerts with the rule, the numbers and counts; filter by status', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json(
        o.queryParameters['status'] == 'resolved'
            ? listJson([], open: 2)
            : listJson([alertJson(), alertJson(id: 'a2', rule: 'answer_rate', value: 33.3, threshold: 50)], open: 2),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    expect(find.text('B2 林小明 · 連續缺席'), findsOneWidget);
    expect(find.textContaining('連續缺席 3 次'), findsOneWidget);
    expect(find.textContaining('最近作答率 33.3%（門檻 50%）'), findsOneWidget);
    expect(find.text('待關懷 2'), findsOneWidget);
    expect(find.textContaining('不會通知學生'), findsOneWidget);
    // Loads the full superset once (including cleared) and filters in memory.
    expect(api.calls('GET', '/courses/c1/alerts').single.queryParameters, {'include_cleared': '1'});

    await tester.tap(find.byKey(const ValueKey('alert-filter-resolved')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('alerts-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('alert-show-cleared')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/alerts'), hasLength(1));
  });

  testWidgets('staff: mark an alert resolved with a note', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json(listJson([alertJson(rev: 4)])),
      'PATCH /courses/c1/alerts/a1': (o) async {
        sent = bodyOf(o);
        return json(alertJson(status: 'resolved', note: '已面談', rev: 5));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    await tester.tap(find.byKey(const ValueKey('alert-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alert-status-resolved')));
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('alert-note')), matching: find.byType(EditableText)), '已面談');
    await tester.tap(find.byKey(const ValueKey('alert-save')));
    await tester.pumpAndSettle();
    expect(sent, {'rev': 4, 'status': 'resolved', 'note': '已面談'});
    expect(find.byKey(const ValueKey('alert-save')), findsNothing);
    expect(api.calls('GET', '/courses/c1/alerts'), hasLength(2)); // reloaded
  });

  testWidgets('staff: send the care message once; the API refusal is shown', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json(listJson([alertJson()])),
      'POST /courses/c1/alerts/a1/care': (o) async {
        sent = bodyOf(o);
        return json(alertJson(status: 'cared', careSentAt: DateTime(2026, 12, 1).millisecondsSinceEpoch, rev: 1));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    await tester.tap(find.byKey(const ValueKey('alert-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alert-care')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不會提及學習預警'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('alert-care-message')), matching: find.byType(EditableText)),
      '最近還好嗎？',
    );
    await tester.tap(find.byKey(const ValueKey('alert-care-send')));
    await tester.pumpAndSettle();
    expect(sent, {'message': '最近還好嗎？'});
    expect(find.byKey(const ValueKey('alert-care-sent')), findsOneWidget);
    expect(find.byKey(const ValueKey('alert-care')), findsNothing);
  });

  testWidgets('staff: no device → the error is explained in the dialog', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json(listJson([alertJson()])),
      'POST /courses/c1/alerts/a1/care': (o) async => FakeResponse.error(409, 'alerts.errNoDevice'),
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    await tester.tap(find.byKey(const ValueKey('alert-a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alert-care')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alert-care-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('請改用其他方式聯繫'), findsOneWidget);
  });

  testWidgets('staff: alert settings — thresholds, a rule off, the department; out of range blocks saving', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json(listJson([], open: 0)),
      'GET /courses/c1/alert-settings': (o) async => json(settingsJson(rev: 3)),
      'PUT /courses/c1/alert-settings': (o) async {
        sent = bodyOf(o);
        return json({...settingsJson(rev: 4), ...sent!});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    await tester.tap(find.byKey(const ValueKey('alert-settings')));
    await tester.pumpAndSettle();
    EditableText field(String key) => tester.widget(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)));
    expect(field('alert-field-consecutive_absence-count').controller.text, '2');

    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('alert-field-consecutive_absence-count')), matching: find.byType(EditableText)),
      '1',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('alert-settings-save')));
    await tester.pump();
    expect(sent, isNull); // below the minimum of 2

    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('alert-field-consecutive_absence-count')), matching: find.byType(EditableText)),
      '3',
    );
    await tester.tap(find.byKey(const ValueKey('alert-rule-grade')));
    await tester.enterText(
      find.descendant(of: find.byKey(const ValueKey('alert-department')), matching: find.byType(EditableText)),
      '資訊工程學系',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('alert-settings-save')));
    await tester.tap(find.byKey(const ValueKey('alert-settings-save')));
    await tester.pumpAndSettle();
    expect(sent?['rev'], 3);
    expect(sent?['consecutive_absence'], {'enabled': true, 'count': 3});
    expect(sent?['grade'], {'enabled': false, 'below': 60});
    expect(sent?['department'], '資訊工程學系');
    expect(find.byKey(const ValueKey('alert-settings-save')), findsNothing);
  });

  testWidgets('staff on a wide screen reach alerts from the stats tab', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/stats/summary': (o) async => json({'closed_sessions': 0, 'results': <Object>[], 'next_cursor': null}),
      'GET /courses/c1/alerts': (o) async => json(listJson([alertJson()])),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', size: _large);
    await tester.tap(find.byKey(const ValueKey('stats-alerts')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('alert-a1')), findsOneWidget);
  });
}
