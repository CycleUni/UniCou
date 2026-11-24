import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> school(Map<String, dynamic> table, {int? updatedAt}) => {
  ...table,
  'updated_at': updatedAt,
  'updated_by': updatedAt == null ? null : 'admin',
};

void main() {
  testWidgets('school table: from the admin menu; a refused save says how many courses would break', (tester) async {
    var refuse = true;
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      'GET /courses': (o) async => json({'results': <Object>[]}),
      'GET /admin/users': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /admin/settings/periods': (o) async => json(school(periodTable())),
      'PUT /admin/settings/periods': (o) async {
        sent = bodyOf(o);
        if (refuse) {
          return FakeResponse.error(
            400,
            'common.errValidation',
            extra: {
              'fields': {'periods': 'courses.validation.periodsMeetingOutOfRange'},
              'course_count': 3,
            },
          );
        }
        return json(school({...sent!, 'source': 'school'}, updatedAt: DateTime(2026, 11, 23, 9).millisecondsSinceEpoch));
      },
    }, me: meJson(id: 'admin', role: 'admin'));
    final c = await bootApp(tester, api, location: '/admin/users', size: const Size(1280, 1600));
    await tester.tap(find.text('節次表'));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/admin/periods');
    expect(find.text('學校預設節次表'), findsOneWidget);
    expect(find.text('來源：內建'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-periods-reset')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('admin-periods-edit')));
    await tester.pumpAndSettle();
    for (var i = 13; i >= 10; i--) {
      await tester.tap(find.byKey(ValueKey('period-remove-$i')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect((sent!['periods'] as List).length, 10);
    expect(find.textContaining('有 3 門沿用學校預設的課程'), findsOneWidget);
    expect(find.byKey(const ValueKey('period-editor')), findsOneWidget);

    refuse = false;
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('period-editor')), findsNothing);
    expect(find.text('已儲存節次表'), findsOneWidget);
  });

  testWidgets('school table: back to the built-in one → DELETE; a conflict shows the course count', (tester) async {
    final api = await signedInApi({
      'GET /courses': (o) async => json({'results': <Object>[]}),
      'GET /admin/settings/periods': (o) async => json(
        school(
          periodTable(rows: builtinPeriodRows.take(10).toList(), source: 'school'),
          updatedAt: DateTime(2026, 11, 20, 8, 30).millisecondsSinceEpoch,
        ),
      ),
      'DELETE /admin/settings/periods': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'periods': 'courses.validation.periodsMeetingOutOfRange'},
          'course_count': 2,
        },
      ),
    }, me: meJson(id: 'admin', role: 'admin'));
    await bootApp(tester, api, location: '/admin/periods', size: const Size(1280, 1600));
    expect(find.text('來源：學校預設'), findsOneWidget);
    expect(find.text('最後更新：2026-11-20 08:30'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admin-periods-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/admin/settings/periods'), hasLength(1));
    expect(find.byKey(const ValueKey('admin-periods-conflict')), findsOneWidget);
    expect(find.textContaining('有 2 門沿用學校預設的課程'), findsOneWidget);
  });
}
