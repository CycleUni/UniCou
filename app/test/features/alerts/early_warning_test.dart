import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, Object?> studentJson({String id = 'u2', String? decision, String? note, List<String> newRules = const []}) => {
  'user_id': id,
  'display_name': '林小明',
  'student_no': 'B2',
  'seat_no': 2,
  'decision': decision,
  'note': note,
  'decided_at': decision == null ? null : DateTime(2026, 12, 1).millisecondsSinceEpoch,
  'decided_by_name': decision == null ? null : '王老師',
  'reasons': [
    {
      'rule': 'correct_rate',
      'value': 20,
      'threshold': 40,
      'total': 5,
      'record_count': 1,
      'records': [
        {'type': 'activity', 'id': 'a1', 'title': '隨堂題一', 'at': DateTime(2026, 11, 30).millisecondsSinceEpoch},
      ],
    },
  ],
  'new_rules': newRules,
};

Map<String, Object?> draftJson(List<Map<String, Object?>> students, {int week = 4, bool enabled = true}) => {
  'enabled': enabled,
  'since': 1,
  'week': week,
  'counts': {'pending': 0, 'confirmed': 0, 'excluded': 0},
  'students': students,
};

const _large = Size(1280, 900);
const _path = '/courses/c1/stats/early-warning';

void main() {
  testWidgets('staff: reached from the alerts page; each reason opens to its records', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/alerts': (o) async => json({'results': <Object>[], 'counts': <String, Object>{}}),
      'GET /courses/c1/early-warning': (o) async => json(draftJson([studentJson()])),
    });
    await bootApp(tester, api, location: '/courses/c1/stats/alerts', size: _large);
    await tester.tap(find.byKey(const ValueKey('alert-early-warning')));
    await tester.pumpAndSettle();
    expect(find.text('B2 林小明'), findsOneWidget);
    expect(find.text('最近答對率 20%（門檻 40%）'), findsOneWidget);
    expect(find.textContaining('系統不會通知任何人'), findsOneWidget);
    expect(find.textContaining('隨堂題一'), findsNothing);
    await tester.tap(find.text('最近答對率 20%（門檻 40%）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('隨堂題一'), findsOneWidget);
  });

  testWidgets('staff: confirm with one tap, then download the sheet', (tester) async {
    String? decision;
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/early-warning': (o) async => json(draftJson([studentJson(decision: decision)])),
      'PUT /courses/c1/early-warning/u2': (o) async {
        sent = bodyOf(o);
        decision = sent!['decision'] as String?;
        return json(studentJson(decision: decision));
      },
      'POST /courses/c1/early-warning/handoff': (o) async => json('csv'),
    });
    await bootApp(tester, api, location: _path, size: _large);
    expect(find.byKey(const ValueKey('ew-export')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ew-confirm-u2')));
    await tester.pumpAndSettle();
    expect(sent, {'decision': 'confirmed'});
    // The list takes the student from the reply; the draft is not read again.
    expect(api.calls('GET', '/courses/c1/early-warning'), hasLength(1));
    expect(find.byKey(const ValueKey('ew-empty')), findsOneWidget);
    expect(api.calls('POST', '/courses/c1/early-warning/handoff'), isEmpty);

    await tester.tap(find.byKey(const ValueKey('ew-tab-confirmed')));
    await tester.pumpAndSettle();
    expect(find.textContaining('王老師'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ew-export')));
    await tester.pumpAndSettle();
    expect(api.saved.single.name, 'tutor-handoff.csv');
    expect(api.saved.single.mime, 'text/csv');
  });

  testWidgets('staff: editing the note keeps the rules that started after the decision', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/early-warning': (o) async => json(
        draftJson([
          studentJson(decision: 'confirmed', newRules: ['overdue_homework']),
        ]),
      ),
      'PUT /courses/c1/early-warning/u2': (o) async => json(studentJson(decision: 'confirmed', note: bodyOf(o)['note'] as String?)),
    });
    await bootApp(tester, api, location: _path, size: _large);
    await tester.tap(find.byKey(const ValueKey('ew-tab-confirmed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ew-note-u2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('ew-note-field')), matching: find.byType(EditableText)), '已約談');
    await tester.tap(find.byKey(const ValueKey('ew-note-save')));
    await tester.pumpAndSettle();
    expect(find.text('已約談'), findsOneWidget);
    expect(find.text('決定之後又出現：作業逾期未繳'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/early-warning'), hasLength(1));
  });

  testWidgets('staff: exclude, confirm with a note, take back', (tester) async {
    final sent = <Map<String, dynamic>>[];
    String? decision;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /courses/c1/early-warning': (o) async => json(draftJson([studentJson(decision: decision)], week: 2)),
      'PUT /courses/c1/early-warning/u2': (o) async {
        sent.add(bodyOf(o));
        decision = sent.last['decision'] as String?;
        return json(studentJson(decision: decision));
      },
    });
    await bootApp(tester, api, location: _path, size: _large);
    expect(find.textContaining('建議第 4 週後再看'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ew-exclude-u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ew-tab-excluded')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ew-undo-u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ew-tab-pending')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ew-note-u2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('ew-note-field')), matching: find.byType(EditableText)), '已約談一次');
    await tester.tap(find.byKey(const ValueKey('ew-note-save')));
    await tester.pumpAndSettle();
    expect(sent, [
      {'decision': 'excluded'},
      {'decision': null},
      {'decision': 'confirmed', 'note': '已約談一次'},
    ]);
  });
}
