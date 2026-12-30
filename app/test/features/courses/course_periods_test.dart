import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

Future<FakeApi> api({required String source, List<Map<String, dynamic>>? meetings, Routes extra = const {}, Map<String, dynamic>? me}) =>
    signedInApi({
      ...courseRoutes(),
      'GET /courses/c1': (o) async => json({
        ...courseDetail(),
        'periods': periodTable(source: source),
        'meetings': meetings ?? [meetingJson('m1', 1, 2, 3, location: 'R101')],
      }),
      ...extra,
    }, me: me);

Future<void> openEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('course-periods-edit')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('period-editor')), findsOneWidget);
}

Future<void> removeLast(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    final rows = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('period-remove-'));
    final last = tester.widgetList(rows).length - 1;
    await tester.ensureVisible(find.byKey(ValueKey('period-remove-$last')));
    await tester.tap(find.byKey(ValueKey('period-remove-$last')));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('shows the effective table and its source; a custom table that fits is saved alone', (tester) async {
    Map<String, dynamic>? sent;
    final a = await api(
      source: 'school',
      extra: {
        'PUT /courses/c1/periods': (o) async {
          sent = bodyOf(o);
          return json({
            'periods': {...sent!, 'source': 'course'},
            'meetings': <Object>[],
          });
        },
      },
    );
    await bootApp(tester, a, location: '/courses/c1/settings', size: tall);
    final card = find.byKey(const ValueKey('course-periods-card'));
    expect(find.descendant(of: card, matching: find.text('來源：學校預設')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('共 14 節，08:10–22:00')), findsOneWidget);
    expect(find.byKey(const ValueKey('course-periods-reset')), findsNothing);

    await openEditor(tester);
    // Prefilled from the current table; the meeting uses periods 3–4, so dropping the last ten fits.
    expect(find.byKey(const ValueKey('period-row-13')), findsOneWidget);
    await removeLast(tester, 10);
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('course-periods-fit')), findsNothing);
    expect((sent!['periods'] as List).length, 4);
    expect(sent!.containsKey('meetings'), isFalse);
    expect(find.text('已儲存節次表'), findsOneWidget);
  });

  testWidgets('a shorter table that strands meetings: lists the changes, then saves table and adjusted meetings together', (tester) async {
    Map<String, dynamic>? sent;
    final a = await api(
      source: 'course',
      meetings: [
        meetingJson('m1', 1, 0, 1),
        meetingJson('m2', 2, 2, 4, location: 'R1'),
        meetingJson('m3', 3, 5, 6),
      ],
      extra: {
        'PUT /courses/c1/periods': (o) async {
          sent = bodyOf(o);
          return json({
            'periods': {...sent!, 'source': 'course'},
            'meetings': <Object>[],
          });
        },
      },
    );
    await bootApp(tester, a, location: '/courses/c1/settings', size: tall);
    expect(find.text('來源：本課程自訂'), findsOneWidget);
    await openEditor(tester);
    await removeLast(tester, 10);
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('course-periods-fit')), findsOneWidget);
    expect(find.text('週二 第3–5節（10:20–13:10）：改到第4節結束'), findsOneWidget);
    expect(find.text('週三 第6–7節（13:20–15:10）：移除'), findsOneWidget);
    // Cancel: back in the editor, nothing sent.
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(sent, isNull);
    expect(find.byKey(const ValueKey('period-editor')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('course-periods-fit-save')));
    await tester.pumpAndSettle();
    expect(sent!['meetings'], [
      {'weekday': 1, 'period_from': 0, 'period_to': 1, 'location': null},
      {'weekday': 2, 'period_from': 2, 'period_to': 3, 'location': 'R1'},
    ]);
    expect(find.byKey(const ValueKey('period-editor')), findsNothing);
  });

  testWidgets('a refusal anyway (meetings changed meanwhile) shows on the editor', (tester) async {
    final a = await api(
      source: 'school',
      extra: {
        'PUT /courses/c1/periods': (o) async => FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'periods': 'courses.validation.periodsMeetingOutOfRange'},
          },
        ),
      },
    );
    await bootApp(tester, a, location: '/courses/c1/settings', size: tall);
    await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.text('有上課時間不在新的節次表中，請先調整上課時間'), findsOneWidget);
    expect(find.byKey(const ValueKey('period-editor')), findsOneWidget);
  });

  testWidgets('templates: my own table and the school default', (tester) async {
    final a = await api(
      source: 'school',
      extra: {'GET /periods': (o) async => json(periodTable(rows: builtinPeriodRows.take(5).toList(), source: 'school'))},
      me: {
        ...meJson(),
        'periods': periodTable(
          rows: const [
            ['A', '08:00', '09:30'],
          ],
          source: 'user',
        ),
      },
    );
    await bootApp(tester, a, location: '/courses/c1/settings', size: tall);
    await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('period-template-mine')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('period-row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('period-row-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('period-template-school')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('period-row-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('period-row-5')), findsNothing);
  });

  testWidgets('back to the school default → DELETE; refused when meetings would not fit', (tester) async {
    var refuse = true;
    final a = await api(
      source: 'course',
      extra: {
        'DELETE /courses/c1/periods': (o) async => refuse
            ? FakeResponse.error(
                400,
                'common.errValidation',
                extra: {
                  'fields': {'periods': 'courses.validation.periodsMeetingOutOfRange'},
                },
              )
            : json({'periods': periodTable(), 'meetings': <Object>[]}),
      },
    );
    await bootApp(tester, a, location: '/courses/c1/settings', size: tall);
    await tester.tap(find.byKey(const ValueKey('course-periods-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('course-periods-error')), findsOneWidget);
    expect(find.text('學校預設的節次比本課程的上課時間少。請先到「上課時間」調整，再改回學校預設。'), findsOneWidget);

    refuse = false;
    await tester.tap(find.byKey(const ValueKey('course-periods-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(a.calls('DELETE', '/courses/c1/periods'), hasLength(2));
    expect(find.byKey(const ValueKey('course-periods-error')), findsNothing);
  });
}
