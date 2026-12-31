import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

const large = Size(1280, 900);

Future<FakeApi> staffApi(Routes extra, {List<Map<String, dynamic>>? list}) => signedInApi({
  ...activityRoutes(
    list: list ?? [activityRow(), activityRow(id: 'q2', title: '心得', type: 'text', status: 'draft')],
  ),
  'GET /courses/c1/folders': (o) async => json({
    'results': [
      {'id': 'f1', 'name': '第一章', 'sort': 0},
    ],
  }),
  ...extra,
});

void main() {
  testWidgets('large: list and editor side by side; folder filter queries the API', (tester) async {
    final api = await staffApi({});
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    expect(find.text('問答題 · 草稿'), findsOneWidget);
    expect(find.text('選擇左側題目，或新增一題'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-prompt')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);
    expect(currentPath(c), '/courses/c1/activities');

    await tester.tap(find.byKey(const ValueKey('folder-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章').last);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/activities').last.queryParameters['folder'], 'f1');
  });

  testWidgets('compact: a row opens its own page', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities');
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    // Pushed above the list (go_router keeps the shell location for pushes).
    expect(find.text('編輯題目'), findsOneWidget);
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);
  });

  testWidgets('play opens the activity and goes to its console', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/open': (o) async => json({'activity_id': 'q1', 'run_no': 1, 'phase': 'open', 'ends_at': null}),
    });
    final c = await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-play')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls('POST', '/activities/q1/open'), hasLength(1));
    expect(currentPath(c), '/courses/c1/live/q1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('schedule play: ready → scheduled shows the time, cancel returns to ready (T-LIVE-14)', (tester) async {
    var scheduled = false;
    final openAt = DateTime.utc(2030, 1, 2, 1, 30).millisecondsSinceEpoch; // 09:30 Taipei
    final api = await staffApi({
      'GET /activities/q1': (o) async => json({
        ...activityJson(status: scheduled ? 'scheduled' : 'ready'),
        if (scheduled) 'scheduled_open_at': openAt,
        if (scheduled) 'scheduled_close_at': null,
      }),
      'PUT /activities/q1/schedule': (o) async {
        scheduled = true;
        return json({'activity_id': 'q1', 'status': 'scheduled', 'scheduled_open_at': openAt, 'scheduled_close_at': null});
      },
      'DELETE /activities/q1/schedule': (o) async {
        scheduled = false;
        return json({'activity_id': 'q1', 'status': 'ready', 'scheduled_open_at': null, 'scheduled_close_at': null});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-unschedule')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('act-schedule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-save')));
    await tester.pumpAndSettle();
    final put = api.calls('PUT', '/activities/q1/schedule');
    expect(put, hasLength(1));
    expect((put.single.data as Map)['open_at'], isA<int>());
    expect((put.single.data as Map)['close_at'], isNull);
    expect(find.text('已排程'), findsWidgets);
    expect(find.text('將於 2030-01-02 09:30 自動開放作答'), findsOneWidget);
    expect(find.byKey(const ValueKey('act-schedule')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-unschedule')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/activities/q1/schedule'), hasLength(1));
    expect(find.byKey(const ValueKey('act-schedule')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-scheduled-at')), findsNothing);
  });

  testWidgets('duplicate selects the copy; delete asks first and clears the selection', (tester) async {
    final api = await staffApi({
      'POST /activities/q1/duplicate': (o) async => json(activityJson(id: 'q3', title: '1+1=? 複本'), 201),
      'GET /activities/q3': (o) async => json(activityJson(id: 'q3', title: '1+1=? 複本')),
      'DELETE /activities/q3': (o) async => const FakeResponse(204),
      'POST /activities/q3/restore': (o) async => json(activityJson(id: 'q3', title: '1+1=? 複本')),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    // List + detail: the detail has its own "edit question" title with the status beside it.
    expect(find.byKey(const ValueKey('act-status')), findsOneWidget);
    expect(find.text('編輯題目'), findsOneWidget);
    // Copy and delete sit in the "more" menu, not in the action row.
    expect(find.byKey(const ValueKey('act-duplicate')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-duplicate')));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q3'), hasLength(1));
    expect(find.widgetWithText(TextField, '1+1=? 複本'), findsOneWidget);

    final listCalls = api.calls('GET', '/courses/c1/activities').length;
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/activities/q3'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/activities').length, listCalls + 1);
    expect(find.text('選擇左側題目，或新增一題'), findsOneWidget);

    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q3/restore'), hasLength(1));
    expect(api.calls('GET', '/courses/c1/activities').length, listCalls + 2);
  });

  testWidgets('photo answers: the date they are deleted, kept another year from the more menu', (tester) async {
    Map<String, dynamic> closed(Map<String, dynamic> extra) => {...activityJson(status: 'closed'), ...extra};
    final noon = DateTime(2027, 5, 1, 12).millisecondsSinceEpoch;
    final later = DateTime(2028, 5, 1, 12).millisecondsSinceEpoch;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(closed({'images_expire_at': noon, 'images_expired': false})),
      'GET /activities/q2': (o) async => json(closed({'id': 'q2', 'images_expire_at': noon, 'images_expired': true})),
      'POST /activities/q1/keep-images': (o) async => json({'images_expire_at': later, 'images_expired': false}),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    String line() => tester.widget<Text>(find.byKey(const ValueKey('act-images-expiry'))).data!;
    expect(line(), contains('2027'));
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-keep-images')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/keep-images'), hasLength(1));
    expect(line(), contains('2028'));

    // Already deleted: says so and offers nothing.
    await tester.tap(find.byKey(const ValueKey('activity-q2')));
    await tester.pumpAndSettle();
    expect(line(), contains('已超過保存期限'));
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-keep-images')), findsNothing);
  });

  testWidgets('an expired photo answer says so and is not requested', (tester) async {
    final answer = Answer.fromJson(const {'file_id': 'f1', 'note': 'n', 'file_expired': true});
    expect(answer.fileExpired, isTrue);
    await pumpApp(tester, MediaImage(fileId: answer.fileId!, url: answer.fileUrl, expired: answer.fileExpired));
    expect(find.text('圖片已超過保存期限而刪除'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting a live question is refused by the server and explained', (tester) async {
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(activityJson(status: 'closed')),
      'DELETE /activities/q1': (o) async => FakeResponse.error(409, 'live.errStillOpen'),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('act-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text('題目仍在進行中，請先停止'), findsOneWidget);
  });

  testWidgets('student: played questions only, a closed one opens its result page', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        list: [activityRow(status: 'closed')],
        activity: activityJson(status: 'closed', withKey: false),
      ),
      'GET /activities/q1/my-response': (o) async => json({'source': 'd1', 'phase': 'closed', 'run_no': 1, 'results': <Object>[]}),
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/activities', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('new-activity')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-closed')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('large: the open question follows what happens in class, and unsaved edits stay', (tester) async {
    var q1 = activityJson();
    final api = await staffApi({'GET /activities/q1': (o) async => json(q1)});
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    final status = find.descendant(of: find.byKey(const ValueKey('act-status')), matching: find.byType(Text));
    expect(find.byKey(const ValueKey('act-play')), findsOneWidget);

    api.live.last.push(
      'activity.opened',
      seq: 1,
      data: {'id': 'q1', 'activity_id': 'q1', 'run_no': 2, 'kind': 'question', 'title': '1+1=?'},
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-console')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-play')), findsNothing);

    // The run number moves on with the reading after the end: the form must not be built anew over the edits.
    await tester.enterText(find.byKey(const ValueKey('act-title')), '改過的標題');
    await tester.pumpAndSettle();
    q1 = {...activityJson(status: 'closed'), 'run_no': 2};
    api.live.last.push('activity.settled', seq: 2, data: {'activity_id': 'q1', 'run_no': 2, 'response_count': 3});
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(status).data, '已結束');
    expect(find.byKey(const ValueKey('act-console')), findsNothing);
    expect(find.text('改過的標題'), findsOneWidget);
  });

  testWidgets('large: picking another question with unsaved edits asks before dropping them', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('activity-q1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('act-title')), '改過的標題');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('activity-q2')));
    await tester.pumpAndSettle();
    expect(find.text('有未儲存的變更'), findsOneWidget);
    // Cancel: stays on q1 with the edit.
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(find.text('改過的標題'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('activity-q2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.text('改過的標題'), findsNothing);
  });

  testWidgets('compact: new exam, in the exams view, opens exam creation; radio hint uses circle copy', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities');
    expect(find.text('新增題目'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bank-exams')));
    await tester.pumpAndSettle();
    expect(find.text('新增考卷'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('activities-empty-new-exam')));
    await tester.pumpAndSettle();
    expect(find.text('新增考卷'), findsOneWidget);
    expect(find.text('考卷必須設定標題。學生在開考前即可看到標題，請勿包含題目內容。'), findsOneWidget);
    expect(find.byKey(const ValueKey('item-add')), findsOneWidget);
    expect(find.text('點選圓圈標記正確答案（可不設正確答案）'), findsOneWidget);
  });

  testWidgets('large: new exam opens exam editor in side-by-side detail panel', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    await tester.tap(find.byKey(const ValueKey('bank-exams')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('activities-empty-new-exam')));
    await tester.pumpAndSettle();
    expect(find.text('考卷必須設定標題。學生在開考前即可看到標題，請勿包含題目內容。'), findsOneWidget);
    expect(find.byKey(const ValueKey('item-add')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bank-questions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-activity')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('item-add')), findsNothing);
    expect(find.text('點選圓圈標記正確答案（可不設正確答案）'), findsOneWidget);
  });

  for (final (size, scale) in const [(Size(778, 500), 1.0), (Size(840, 800), 1.0), (Size(390, 500), 1.0), (Size(390, 844), 2.0)]) {
    testWidgets('$size, text x$scale: the tools and the questions are one scroll, no button is cut off', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final api = await staffApi(
        {},
        list: [for (var i = 1; i <= 20; i++) activityRow(id: 'q$i', title: '題目 $i')],
      );
      await bootApp(tester, api, location: '/courses/c1/activities', size: size);
      final search = find.byKey(const ValueKey('bank-search'));
      final list = find.ancestor(of: search, matching: find.byType(CustomScrollView));
      expect(find.descendant(of: list, matching: find.byKey(const ValueKey('activity-q1'))), findsOneWidget);
      final pane = tester.getRect(list);
      for (final (view, label) in [('bank-exams', '新增考卷'), ('bank-questions', '新增題目')]) {
        await tester.tap(find.byKey(ValueKey(view)));
        await tester.pumpAndSettle();
        final button = tester.getRect(find.descendant(of: list, matching: find.widgetWithText(UButton, label)));
        expect(button.right, lessThanOrEqualTo(pane.right), reason: label);
      }
      final row = find.byKey(const ValueKey('activity-q1'));
      final before = tester.getTopLeft(row).dy - tester.getTopLeft(search).dy;
      final at = tester.getTopLeft(search).dy;
      // The wheel over the tools.
      await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(search), scrollDelta: const Offset(0, 60)));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(search).dy, lessThan(at));
      expect(tester.getTopLeft(row).dy - tester.getTopLeft(search).dy, before);
    });
  }

  testWidgets('the search box keeps the focus while nothing matches and when it is cleared', (tester) async {
    final api = await staffApi({});
    await bootApp(tester, api, location: '/courses/c1/activities', size: large);
    final search = find.byKey(const ValueKey('bank-search'));
    final field = find.descendant(of: search, matching: find.byType(EditableText));
    await tester.tap(search);
    for (final (text, shown) in [('nobody', findsNothing), ('', findsOneWidget)]) {
      await tester.enterText(search, text);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('activity-q1')), shown);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    }
  });

  group('exams have their own list', () {
    Map<String, dynamic> exam() => activityRow(id: 'e1', title: '期中考')..['kind'] = 'exam';

    testWidgets('questions leave exams out; the other view asks for exams only, with its own button', (tester) async {
      final api = await staffApi({}, list: [activityRow(), exam()]);
      await bootApp(tester, api, location: '/courses/c1/activities', size: large);
      expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-e1')), findsNothing);
      expect(find.byKey(const ValueKey('new-activity')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-exam')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('bank-exams')));
      await tester.pumpAndSettle();
      expect(api.calls('GET', '/courses/c1/activities').last.queryParameters['kind'], 'exam');
      expect(find.byKey(const ValueKey('activity-e1')), findsOneWidget);
      expect(find.byKey(const ValueKey('activity-q1')), findsNothing);
      expect(find.byKey(const ValueKey('new-exam')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-activity')), findsNothing);
      expect(find.byKey(const ValueKey('kind-filter')), findsNothing);
      expect(find.text('選擇左側考卷，或新增一份'), findsOneWidget);
    });

    testWidgets('no exam yet: says so, offers one, and the way back to the questions stays', (tester) async {
      final api = await staffApi({}, list: [activityRow()]);
      await bootApp(tester, api, location: '/courses/c1/activities');
      await tester.tap(find.byKey(const ValueKey('bank-exams')));
      await tester.pumpAndSettle();
      expect(find.text('尚無考卷'), findsOneWidget);
      expect(find.byKey(const ValueKey('activities-empty-new-exam')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bank-questions')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-q1')), findsOneWidget);
    });
  });
}
