import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_monitor_test.dart' show eventJson, viewJson;

int at(int h, int m, [int s = 0]) => DateTime.utc(2026, 12, 4, h - 8, m, s).millisecondsSinceEpoch;

/// The teacher's page with what the exam integrity spec added, and without it (an older server).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Finder keyed(String k) => find.byKey(ValueKey(k));
  String text(WidgetTester tester, String k) => tester.widget<Text>(keyed(k)).data!;

  /// The three students of [viewJson] with [added] on top, by user id.
  Map<String, Object?> view(Map<String, Map<String, Object?>> added, {List<Map<String, Object?>>? events}) {
    final v = viewJson(events: events);
    return {
      ...v,
      'students': [
        for (final s in (v['students']! as List<Object?>).cast<Map<String, Object?>>()) {...s, ...?added[s['user_id']]},
      ],
    };
  }

  Future<FakeApi> open(WidgetTester tester, Map<String, Object?> v, {Size size = const Size(1280, 1600)}) async {
    final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/monitor': (o) async => json(v)});
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: size);
    await connectLive(tester, api);
    await tester.pumpAndSettle();
    return api;
  }

  const complete = {'data': 'ok', 'gap_ms': 0, 'last_seen_at': null, 'blur_ms': 0, 'no_fullscreen_ms': 0, 'fullscreen_unsupported': false};

  for (final size in const [Size(1280, 1600), Size(390, 2400)]) {
    testWidgets('whether the data is complete, in neutral words (${size.width.toInt()} wide)', (tester) async {
      await open(
        tester,
        view({
          's1': {...complete, 'data': 'gaps', 'gap_ms': 240000, 'last_seen_at': at(10, 32), 'blur_ms': 65000, 'no_fullscreen_ms': 12000},
          's2': {...complete, 'data': 'none', 'gap_ms': 600000, 'fullscreen_unsupported': true},
          's3': complete,
        }),
        size: size,
      );
      expect(text(tester, 'exam-monitor-student-s1-data'), '缺少 4 分 0 秒 的資料');
      expect(text(tester, 'exam-monitor-student-s1-last-seen'), '最後回報 10:32:00');
      expect(text(tester, 'exam-monitor-student-s1-blur'), '視窗失焦共 1 分 5 秒');
      expect(text(tester, 'exam-monitor-student-s1-no-fullscreen'), '不在全螢幕共 12 秒');
      expect(text(tester, 'exam-monitor-student-s2-data'), '沒有監控資料（10 分 0 秒）');
      expect(keyed('exam-monitor-student-s2-last-seen'), findsNothing);
      expect(text(tester, 'exam-monitor-student-s2-fullscreen-unsupported'), '瀏覽器不支援全螢幕');
      // No paper yet: nothing to say about its data.
      expect(text(tester, 'exam-monitor-student-s3-data'), '–');
      expect(find.textContaining('不代表作弊'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(1280, 1600), Size(390, 2400)]) {
    testWidgets('a student without limits is marked (${size.width.toInt()} wide)', (tester) async {
      await open(
        tester,
        view({
          's1': {'no_limits': true},
          's2': {'no_limits': false},
        }),
        size: size,
      );
      expect(text(tester, 'exam-monitor-student-s1-no-limits'), '不受限制');
      expect(keyed('exam-monitor-student-s2-no-limits'), findsNothing);
      expect(keyed('exam-monitor-student-s3-no-limits'), findsNothing);
    });
  }

  testWidgets('complete and unknown data; missing data makes nobody suspicious', (tester) async {
    await open(
      tester,
      view({
        's1': {...complete, 'last_seen_at': at(10, 0)},
        's2': {...complete, 'data': 'unknown', 'last_seen_at': at(10, 0)},
        's3': {...complete, 'state': 'in_progress', 'data': 'none', 'gap_ms': 600000},
      }),
    );
    expect(text(tester, 'exam-monitor-student-s1-data'), '完整');
    expect(text(tester, 'exam-monitor-student-s2-data'), 'App 未回報，無法判斷');
    await tester.tap(keyed('exam-monitor-only-suspicious'));
    await tester.pumpAndSettle();
    expect(keyed('exam-monitor-student-s1-state'), findsOneWidget);
    expect(keyed('exam-monitor-student-s3-state'), findsNothing);
  });

  testWidgets('time in the picker, and what came after the hand-in, in neutral words', (tester) async {
    const none = {'leave_count': 0, 'away_ms': 0, 'signal_count': 0, 'no_fullscreen_ms': 0};
    await open(
      tester,
      view({
        's1': {
          ...complete,
          'picker_ms': 40000,
          'after_submit': {'leave_count': 2, 'away_ms': 65000, 'signal_count': 3, 'no_fullscreen_ms': 12000},
        },
        's2': {...complete, 'picker_ms': 0, 'after_submit': none},
      }),
    );
    expect(text(tester, 'exam-monitor-student-s1-picker'), '上傳用的相機或檔案視窗共 40 秒');
    expect(text(tester, 'exam-monitor-student-s1-after-submit'), '交卷後（仍可修改時）：離開作答畫面 2 次，共 1 分 5 秒、其他紀錄 3 筆、不在全螢幕共 12 秒');
    expect(keyed('exam-monitor-student-s2-picker'), findsNothing);
    expect(keyed('exam-monitor-student-s2-after-submit'), findsNothing);
  });

  testWidgets('only what is above zero is told of the time after the hand-in', (tester) async {
    await open(
      tester,
      view({
        's1': {
          ...complete,
          'after_submit': {'leave_count': 0, 'away_ms': 0, 'signal_count': 0, 'no_fullscreen_ms': 12000},
        },
      }),
      size: const Size(390, 2400),
    );
    expect(text(tester, 'exam-monitor-student-s1-after-submit'), '交卷後（仍可修改時）：不在全螢幕共 12 秒');
  });

  testWidgets('sorting by the missing time', (tester) async {
    await open(
      tester,
      view({
        's1': complete,
        's2': {...complete, 'data': 'gaps', 'gap_ms': 240000},
        's3': complete,
      }),
    );
    double y(String uid) => tester.getTopLeft(keyed('exam-monitor-student-$uid-away')).dy;
    expect(y('s1'), lessThan(y('s2')));
    // The table scrolls sideways.
    await tester.ensureVisible(find.text('監控資料'));
    await tester.tap(find.text('監控資料'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('監控資料'));
    await tester.pumpAndSettle();
    expect(y('s2'), lessThan(y('s1')));
  });

  testWidgets('an older server: the page as before, nothing said about its data', (tester) async {
    await open(tester, viewJson());
    expect(keyed('exam-monitor-student-s1-away'), findsOneWidget);
    expect(find.text('監控資料'), findsNothing);
    expect(keyed('exam-monitor-student-s1-data'), findsNothing);
    expect(keyed('exam-monitor-data-help'), findsNothing);
    await tester.tap(keyed('exam-monitor-tab-feed'));
    await tester.pumpAndSettle();
    expect(find.textContaining('離開作答畫面 8 秒 · 裝置時間 10:00:00–10:00:08'), findsOneWidget);
  });

  Map<String, Object?> signal(
    String id,
    String kind, {
    String? action,
    int count = 1,
    int? ms,
    bool suspicious = false,
    bool internal = false,
  }) => {
    ...eventJson(id, kind: kind),
    'action': action,
    'count': count,
    'duration_ms': ms,
    'suspicious': suspicious,
    'internal': internal,
    'after_submit': false,
    'no_return': false,
  };

  testWidgets('events: no return, after the hand-in, lengths, the paper’s own text; each suspicious one explained', (tester) async {
    await open(
      tester,
      view(
        const {},
        events: [
          {...eventJson('gone', duration: 90000, suspicious: true), 'returned_at': null, 'no_return': true},
          {...eventJson('lost'), 'returned_at': null, 'duration_ms': null},
          {...eventJson('late', duration: 9000), 'after_submit': true},
          eventJson('left', duration: 8000, suspicious: true),
          eventJson('two', kind: 'multi_device'),
          signal('own', 'clipboard', action: 'paste', count: 2, internal: true),
          signal('paste', 'clipboard', action: 'paste', suspicious: true),
          signal('blur', 'blur', count: 3, ms: 65000),
          signal('out', 'no_fullscreen', ms: 12000),
          signal('unsupported', 'no_fullscreen', action: 'unsupported'),
          signal('picker', 'picker', count: 2, ms: 40000),
          signal('exit', 'fullscreen_exit', suspicious: true),
          signal('split', 'multi_window', suspicious: true),
          signal('shot', 'screenshot', suspicious: true),
          signal('rec', 'recording', suspicious: true),
          signal('new', 'something_new'),
          signal('drop', 'clipboard', action: 'drop', suspicious: true),
          signal('drop-own', 'clipboard', action: 'drop', internal: true),
          signal('print', 'print', count: 2, suspicious: true),
          signal('screens', 'multi_screen'),
          signal('cut', 'clipboard', action: 'cut'),
          signal('odd', 'clipboard', action: 'something_new'),
        ],
      ),
      size: const Size(1280, 6000),
    );
    await tester.tap(keyed('exam-monitor-tab-feed'));
    await tester.pumpAndSettle();
    String line(String id) => text(tester, 'exam-monitor-event-$id-text');
    expect(line('gone'), '離開作答畫面 1 分 30 秒，未收到返回紀錄 · 裝置時間 10:00:00');
    expect(line('lost'), '離開作答畫面，時間長度不明 · 裝置時間 10:00:00');
    expect(line('late'), '離開作答畫面 9 秒 · 交卷後 · 裝置時間 10:00:00–10:00:09');
    expect(line('own'), '貼上在本考卷複製的文字 2 次');
    expect(line('paste'), '貼上 1 次');
    expect(line('blur'), '視窗失焦 3 次 · 共 1 分 5 秒');
    expect(line('out'), '不在全螢幕 1 次 · 共 12 秒');
    expect(line('unsupported'), '瀏覽器不支援全螢幕');
    expect(line('picker'), '開啟相機、相簿或檔案視窗上傳作答 2 次 · 共 40 秒');
    expect(line('new'), '其他紀錄 1 次');
    expect(line('drop'), '拖放文字 1 次');
    expect(line('drop-own'), '拖放本考卷的文字 1 次');
    expect(line('print'), '列印 2 次');
    expect(line('screens'), '使用多個螢幕 1 次');
    expect(line('cut'), '剪下 1 次');
    expect(line('odd'), '其他紀錄 1 次');
    expect(text(tester, 'exam-monitor-why-drop'), text(tester, 'exam-monitor-why-paste'));
    expect(text(tester, 'exam-monitor-why-print'), '曾在作答時開啟列印。也可能是誤按 Ctrl+P。');

    const why = {'gone', 'left', 'two', 'paste', 'exit', 'split', 'shot', 'rec', 'print'};
    for (final id in why) {
      expect(keyed('exam-monitor-flag-$id'), findsOneWidget, reason: id);
      expect(text(tester, 'exam-monitor-why-$id'), contains('也可能是'), reason: id);
    }
    expect(keyed('exam-monitor-flag-drop'), findsOneWidget);
    expect({for (final id in why) text(tester, 'exam-monitor-why-$id')}, hasLength(why.length));
    for (final id in ['lost', 'late', 'own', 'blur', 'out', 'unsupported', 'picker', 'new', 'drop-own', 'screens', 'cut', 'odd']) {
      expect(keyed('exam-monitor-flag-$id'), findsNothing, reason: id);
      expect(keyed('exam-monitor-why-$id'), findsNothing, reason: id);
    }
    expect(tester.takeException(), isNull);
  });
}
