import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const tall = Size(1280, 2400);

const short = [
  ['A', '08:00', '09:30'],
  ['B', '09:40', '11:10'],
];

Future<void> pickTime(WidgetTester tester, Key button, String hour, String minute) async {
  await tester.tap(find.byKey(button));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('time-hour')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(hour).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(hour).last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('time-minute')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(minute).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(minute).last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('time-ok')));
  await tester.pumpAndSettle();
}

Future<void> openEditor(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('my-periods-edit')));
  await tester.tap(find.byKey(const ValueKey('my-periods-edit')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('period-editor')), findsOneWidget);
}

Map<String, dynamic> meWith(Map<String, dynamic> periods) => {...meJson(), 'periods': periods};

void main() {
  testWidgets('personal table: view, customise (add, label, times, reorder), save → PUT /me/periods and the account shows it', (
    tester,
  ) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...courseRoutes(),
      'PUT /me/periods': (o) async {
        sent = bodyOf(o);
        return json({...sent!, 'source': 'user'});
      },
    }, me: meWith(periodTable(rows: short, source: 'school')));
    await bootApp(tester, api, location: '/me/periods', size: tall);
    // Wide: the menu beside the section, which carries its own title.
    expect(find.descendant(of: find.byKey(const ValueKey('my-periods')), matching: find.text('我的節次表')), findsOneWidget);
    expect(find.text('來源：學校預設'), findsOneWidget);
    expect(find.text('共 2 節，08:00–11:10'), findsOneWidget);
    expect(find.byKey(const ValueKey('my-periods-reset')), findsNothing);

    await openEditor(tester);
    expect(find.byKey(const ValueKey('period-row-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('period-add')));
    await tester.pumpAndSettle();
    // The next letter, starting 10 minutes after the last period, as long as it.
    expect(
      tester
          .widget<TextField>(find.descendant(of: find.byKey(const ValueKey('period-label-2')), matching: find.byType(TextField)))
          .controller!
          .text,
      'C',
    );
    expect(find.descendant(of: find.byKey(const ValueKey('period-start-2')), matching: find.text('11:20')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('period-end-2')), matching: find.text('12:50')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('period-label-2')), '午休');
    await pickTime(tester, const ValueKey('period-start-2'), '07', '00');
    await pickTime(tester, const ValueKey('period-end-2'), '07', '50');
    // Out of order: refused on the client.
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('period-row-2')), matching: find.text('與上一節重疊或順序錯誤')), findsOneWidget);
    expect(api.calls('PUT', '/me/periods'), isEmpty);
    // Move it to the top.
    await tester.tap(find.byKey(const ValueKey('period-up-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('period-up-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(sent, {
      'periods': [
        {'label': '午休', 'start_time': '07:00', 'end_time': '07:50'},
        {'label': 'A', 'start_time': '08:00', 'end_time': '09:30'},
        {'label': 'B', 'start_time': '09:40', 'end_time': '11:10'},
      ],
    });
    expect(find.byKey(const ValueKey('period-editor')), findsNothing);
    expect(find.text('已儲存節次表'), findsOneWidget);
    expect(find.text('來源：個人自訂'), findsOneWidget);
    expect(find.text('共 3 節，07:00–11:10'), findsOneWidget);
  });

  testWidgets('personal table: client checks for labels; server field errors on their rows; the school template', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /periods': (o) async => json(periodTable()),
      'PUT /me/periods': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'periods.1.end_time': 'periods.validation.endBeforeStart'},
        },
      ),
    }, me: meWith(periodTable(rows: short, source: 'user')));
    await bootApp(tester, api, location: '/me/periods', size: tall);
    await openEditor(tester);
    await tester.enterText(find.byKey(const ValueKey('period-label-1')), 'A');
    await tester.enterText(find.byKey(const ValueKey('period-label-0')), '');
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('period-row-0')), matching: find.text('請輸入名稱')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('period-label-0')), 'A');
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('period-row-1')), matching: find.text('名稱重複')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('period-label-1')), 'B');
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('period-row-1')), matching: find.text('結束時間需晚於開始時間')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('period-template-school')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('period-row-13')), findsOneWidget);
    expect(find.text('結束時間需晚於開始時間'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('period-editor-close')));
    await tester.pumpAndSettle();
    expect(find.text('來源：個人自訂'), findsOneWidget);
  });

  testWidgets('personal table: a renamed period sends its code back', (tester) async {
    Map<String, dynamic>? sent;
    const first = {'label': 'A', 'start_time': '08:00', 'end_time': '09:30', 'code': 'p1'};
    const second = {'label': 'B', 'start_time': '09:40', 'end_time': '11:10'};
    final api = await signedInApi(
      {
        ...courseRoutes(),
        'PUT /me/periods': (o) async {
          sent = bodyOf(o);
          return json({...sent!, 'source': 'user'});
        },
      },
      me: meWith({
        'periods': [first, second],
        'source': 'user',
      }),
    );
    await bootApp(tester, api, location: '/me/periods', size: tall);
    await openEditor(tester);
    await tester.enterText(find.byKey(const ValueKey('period-label-0')), 'M');
    await tester.tap(find.byKey(const ValueKey('period-editor-save')));
    await tester.pumpAndSettle();
    expect(sent, {
      'periods': [
        {...first, 'label': 'M'},
        second,
      ],
    });
  });

  testWidgets('personal table: back to the school default → DELETE /me/periods', (tester) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'DELETE /me/periods': (o) async => json(periodTable()),
    }, me: meWith(periodTable(rows: short, source: 'user')));
    await bootApp(tester, api, location: '/me/periods', size: tall);
    await tester.ensureVisible(find.byKey(const ValueKey('my-periods-reset')));
    await tester.tap(find.byKey(const ValueKey('my-periods-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/me/periods'), hasLength(1));
    expect(find.text('來源：內建'), findsOneWidget);
    expect(find.text('共 14 節，08:10–22:00'), findsOneWidget);
  });
}
