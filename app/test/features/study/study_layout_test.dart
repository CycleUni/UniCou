import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

/// The review tab with more sessions and missed questions than are shown at once.
Future<FakeApi> api({int due = 1, int sessions = 5, int book = 7}) async {
  Map<String, Object?> question(int i) => {
    'item_id': 'i$i',
    'activity_id': 'a1',
    'activity_title': '小考一',
    'course_id': 'c1',
    'course_title': '普通物理',
    'type': 'single',
    'prompt': '第 $i 題：重力加速度大約是多少？',
    'media_file_id': null,
    'reason': 'wrong',
    'due_at': 0,
    'options': <Object>[],
  };
  return signedInApi({
    'GET /me/review/queue': (o) async => json({
      'due_count': due,
      'scheduled_count': 3,
      'learned_count': 5,
      'next_due_at': 86400000,
      'items': [for (var i = 0; i < due; i++) question(i)],
    }),
    'GET /me/review/book': (o) async => json({
      'items': [for (var i = 0; i < book; i++) question(i)],
    }),
    'GET /me/study-plan': (o) async => json({
      'reminder': {'enabled': true, 'hour': 19},
      'events': [
        {'id': 'e1', 'kind': 'exam', 'title': '普通物理期中考試（第一章到第七章）', 'course_title': '普通物理', 'at': 4000000000000, 'days_left': 2},
        {'id': 'e2', 'kind': 'assignment', 'title': '作業二', 'course_title': '普通物理', 'at': 4000000000000, 'days_left': 12},
      ],
      'sessions': [
        for (var i = 0; i < sessions; i++) {'start_at': 4000000000000 + i * 86400000, 'title': '複習 $i'},
      ],
    }),
  }, me: meJson(id: 's1', role: 'student'));
}

double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets('one column on a phone: due, countdown, sessions, book, reminder', (tester) async {
    await bootApp(tester, await api(), location: '/study', size: const Size(390, 2400));
    expect(key('study-one-column'), findsOneWidget);
    final order = [
      top(tester, key('study-due')),
      top(tester, key('study-event-e1')),
      top(tester, find.textContaining('複習 0')),
      top(tester, key('book-i0')),
      top(tester, key('study-reminder')),
    ];
    expect(order, [...order]..sort());
  });

  testWidgets('a wide window: two columns over the whole page, the tabs at their left edge', (tester) async {
    await bootApp(tester, await api(), location: '/study', size: const Size(2560, 1300));
    expect(key('study-two-columns'), findsOneWidget);
    final due = tester.getRect(find.ancestor(of: key('study-due'), matching: find.byType(UObjectCard)).first);
    final countdown = tester.getRect(find.ancestor(of: key('study-event-e1'), matching: find.byType(UObjectCard)).first);
    expect(countdown.left, greaterThan(due.right));
    expect(countdown.right, 2560 - 16);
    expect(tester.getTopLeft(key('questions-sections')).dx, due.left);
    expect(tester.getSize(key('questions-sections')).width, lessThan(400));
    expect(top(tester, key('book-i0')), greaterThan(due.bottom));
    expect(top(tester, key('study-reminder')), greaterThan(countdown.bottom));
  });

  testWidgets('the first 3 sessions and 5 questions, and all of them on request', (tester) async {
    await bootApp(tester, await api(), location: '/study', size: const Size(390, 2400));
    expect(find.textContaining('複習 2'), findsOneWidget);
    expect(find.textContaining('複習 3'), findsNothing);
    expect(key('book-i4'), findsOneWidget);
    expect(key('book-i5'), findsNothing);
    await tester.tap(find.text('顯示全部（5）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('複習 4'), findsOneWidget);
    await tester.ensureVisible(key('study-book-all'));
    await tester.tap(find.text('顯示全部（7）'));
    await tester.pumpAndSettle();
    expect(key('book-i6'), findsOneWidget);
  });

  testWidgets('nothing due: a calm line and the next date, no button', (tester) async {
    await bootApp(tester, await api(due: 0), location: '/study');
    expect(find.text('今天沒有需要複習的題目'), findsOneWidget);
    expect(find.textContaining('下次複習'), findsWidgets);
    expect(key('study-start'), findsNothing);
  });

  testWidgets('320 px at text scale 2 does not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await bootApp(tester, await api(), location: '/study', size: const Size(320, 640));
    await tester.scrollUntilVisible(key('study-reminder-hour'), 300, scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
  });
}
