import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/grades/grade_models.dart';
import 'package:unicou_app/features/grades/grade_whatif.dart';

import '../../helpers/fake_api.dart';
import '../stats/my_stats_test.dart' show myStatsJson, studentApi;

Map<String, Object?> myGradeJson({bool auditing = false}) => {
  'components': [
    {'key': 'attendance', 'weight': 60, 'available': true},
    {'key': 'exam', 'weight': 40, 'available': false},
  ],
  'scores': {'attendance': 0.875, 'exam': null},
  'total': auditing ? null : 87.5,
  'auditing': auditing,
};

void main() {
  // The same cases the server's combine() runs (api/test/lib/gradeCombine.test.ts).
  group('weightedTotal matches the server', () {
    for (final c in (jsonDecode(File('test/fixtures/grade_combine.json').readAsStringSync()) as List).cast<Map<String, dynamic>>()) {
      test(c['name'] as String, () {
        expect(weightedTotal(componentsOf(c), scoresOf(c['scores'])), (c['total'] as num?)?.toDouble());
      });
    }
  });

  test('a guess replaces the real value, and makes an ungraded component count', () {
    final grade = MyGrade.fromJson(Map<String, dynamic>.from(myGradeJson()));
    expect(whatIfTotal(grade, {}), grade.total);
    expect(whatIfTotal(grade, {'exam': 0.5}), 72.5); // 60 × 0.875 + 40 × 0.5
    expect(whatIfTotal(grade, {'exam': 0}), 52.5); // not handed in
    expect(whatIfTotal(grade, {'attendance': 1}), 100); // the exam still does not count
  });

  testWidgets('student: grade what-if recalculates as they type and sends nothing', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async => json(myGradeJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-grade-whatif')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不會送出'), findsOneWidget);
    String total() => tester.widget<Text>(find.byKey(const ValueKey('whatif-total'))).data!;
    expect(total(), '87.5');
    final requests = api.adapter.requests.length;

    final exam = find.descendant(of: find.byKey(const ValueKey('whatif-exam')), matching: find.byType(EditableText));
    await tester.enterText(exam, '50');
    await tester.pumpAndSettle();
    expect(total(), '72.5');
    await tester.enterText(exam, '120');
    await tester.pumpAndSettle();
    expect(find.text('請輸入 0 到 100'), findsOneWidget);
    expect(total(), '87.5');
    expect(api.adapter.requests.length, requests);
  });

  testWidgets('an auditing student gets no what-if', (tester) async {
    final api = await studentApi({
      'GET /courses/c1/me/stats': (o) async => json(myStatsJson()),
      'GET /courses/c1/me/grade': (o) async => json(myGradeJson(auditing: true)),
    });
    await bootApp(tester, api, location: '/courses/c1/stats', settle: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-grade')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-grade-whatif')), findsNothing);
  });
}
