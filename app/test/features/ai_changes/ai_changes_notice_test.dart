import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/ai_changes/ai_changes_repository.dart';

import '../../helpers/ai_changes_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

const _notice = ValueKey('ai-notice');
const _moved = [
  {'field': 'weekday', 'before': 1, 'after': 3},
  {'field': 'period_from', 'before': 0, 'after': 2},
];

Map<String, dynamic> _entry() => {...meetingJson('e1', 3, 2, 3), 'title': '線性代數', 'teacher': null};

void main() {
  /// The timetable with [changes] made by an AI tool; undoing and closing change what is asked next.
  Future<FakeApi> timetable(List<Map<String, dynamic>> changes, {Routes more = const {}, String me = 'teacher'}) => signedInApi({
    ...courseRoutes(),
    'GET /me/timetable': (o) async => json({
      'periods': periodTable(),
      'entries': [_entry()],
    }),
    'GET /ai-changes': (o) async => json({'results': changes}),
    'PUT /ai-changes/dismissals': (o) async => FakeResponse(204, null),
    for (final c in changes)
      'POST /ai-changes/${c['id']}/undo': (o) async {
        c
          ..['undone_at'] = 1
          ..['can_undo'] = false;
        return FakeResponse(204, null);
      },
    ...more,
  }, me: meJson(role: me));

  Future<void> open(WidgetTester tester, FakeApi api, {String at = '/timetable', Size size = const Size(390, 844), int hour = 2}) =>
      bootApp(tester, api, location: at, size: size, extra: [clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 23, hour, 30))]);

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('says that, when, by whom and how much; opens to before and after', (tester) async {
    final api = await timetable([
      aiChangeJson('a', fields: _moved),
      aiChangeJson('b', title: '體育', action: 'delete', canUndo: false, createdAt: 1797500000000),
      aiChangeJson('c', title: '英文', undoneAt: 1797590000000, canUndo: false),
    ]);
    await open(tester, api);
    expect(find.text('透過 AI 工具（MCP）修改'), findsOneWidget);
    // One of the three was taken back already; my own changes carry no name.
    expect(find.textContaining('2 項 · 最後修改 2026-12-1'), findsOneWidget);
    await tap(tester, 'ai-notice-open');
    expect(find.text('星期：週一 → 週三'), findsOneWidget);
    expect(find.text('開始節次：第1節 → 第3節'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-undo-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-undo-b')), findsNothing);
    expect(find.byKey(const ValueKey('ai-cannot-undo-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-undone-c')), findsOneWidget);
  });

  testWidgets('undo asks first: cancelling does nothing, confirming takes it back and reads the page again', (tester) async {
    final api = await timetable([aiChangeJson('a', fields: _moved)]);
    await open(tester, api);
    await tap(tester, 'ai-notice-open');
    await tap(tester, 'ai-undo-a');
    expect(find.text('「線性代數」將恢復為修改前的內容：'), findsOneWidget);
    expect(find.text('星期：週一'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/ai-changes/a/undo'), isEmpty);

    final reads = api.calls('GET', '/me/timetable').length;
    await tap(tester, 'ai-undo-a');
    await tap(tester, 'ai-undo-ok');
    expect(api.calls('POST', '/ai-changes/a/undo').single.data, isNull);
    expect(api.calls('GET', '/me/timetable'), hasLength(reads + 1));
    expect(api.calls('GET', '/ai-changes'), hasLength(2));
    // The list stays open and says so; the notice under it has nothing left to tell.
    expect(find.byKey(const ValueKey('ai-undone-a')), findsOneWidget);
    expect(find.byKey(_notice), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('undoing an AI change to the timetable brings the history button with it', (tester) async {
    var kept = false;
    final api = await timetable(
      [aiChangeJson('a', fields: _moved)],
      more: {
        'GET /me/timetable': (o) async => json({
          'periods': periodTable(),
          'entries': [_entry()],
          'has_history': kept,
        }),
        'POST /ai-changes/a/undo': (o) async {
          kept = true;
          return FakeResponse(204, null);
        },
      },
    );
    await open(tester, api);
    expect(find.byKey(const ValueKey('timetable-history-open')), findsNothing);
    await tap(tester, 'ai-notice-open');
    await tap(tester, 'ai-undo-a');
    await tap(tester, 'ai-undo-ok');
    expect(find.byKey(const ValueKey('timetable-history-open')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('a refused undo says why, and the list is read again', (tester) async {
    final api = await timetable(
      [aiChangeJson('a', fields: _moved)],
      more: {'POST /ai-changes/a/undo': (o) async => FakeResponse.error(409, 'aiChanges.errChangedSince')},
    );
    await open(tester, api);
    await tap(tester, 'ai-notice-open');
    await tap(tester, 'ai-undo-a');
    await tap(tester, 'ai-undo-ok');
    expect(find.textContaining('此項目之後又有修改'), findsOneWidget);
    expect(api.calls('GET', '/ai-changes'), hasLength(2));
    expect(find.byKey(const ValueKey('ai-undo-a')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('closing asks first, then tells the server the newest change of each kind it showed', (tester) async {
    final api = await timetable([
      aiChangeJson('a', createdAt: 1797600000300),
      aiChangeJson('f', target: 'friend', createdAt: 1797600000200),
      aiChangeJson('b', createdAt: 1797600000100),
      // Another page's: neither shown nor closed here.
      aiChangeJson('q', target: 'question_set', createdAt: 1797600000900),
    ]);
    await open(tester, api);
    await tap(tester, 'ai-notice-close');
    expect(find.textContaining('所有裝置'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('PUT', '/ai-changes/dismissals'), isEmpty);
    expect(find.byKey(_notice), findsOneWidget);

    await tap(tester, 'ai-notice-close');
    await tap(tester, 'confirm-ok');
    expect(
      [for (final r in api.calls('PUT', '/ai-changes/dismissals')) bodyOf(r)],
      [
        {'course_id': null, 'target': 'timetable', 'until': 1797600000300},
        {'course_id': null, 'target': 'friend', 'until': 1797600000200},
      ],
    );
    expect(find.byKey(_notice), findsNothing);
    expect(api.calls('GET', '/ai-changes'), hasLength(1));
  });

  testWidgets('a notice that could not be closed stays', (tester) async {
    final api = await timetable(
      [aiChangeJson('a')],
      more: {'PUT /ai-changes/dismissals': (o) async => FakeResponse.error(500, 'common.errInternal')},
    );
    await open(tester, api);
    await tap(tester, 'ai-notice-close');
    await tap(tester, 'confirm-ok');
    expect(find.byKey(_notice), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('nothing without changes, when all are closed or taken back, or when the server cannot say', (tester) async {
    for (final answer in [
      () => json({'results': <Object>[]}),
      () => json({
        'results': [aiChangeJson('a', dismissed: true), aiChangeJson('b', undoneAt: 1)],
      }),
      () => FakeResponse.error(500, 'common.errInternal'),
    ]) {
      final api = await timetable(const [], more: {'GET /ai-changes': (o) async => answer()});
      await open(tester, api);
      expect(api.calls('GET', '/ai-changes'), hasLength(1));
      expect(find.byKey(_notice), findsNothing);
      expect(find.text('線性代數'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('settings: the notice of all sections on the menu, of one on its own page', (tester) async {
    final api = await timetable([
      aiChangeJson('n', target: 'notifications', title: '', createdAt: 1797600000300),
      aiChangeJson('u', target: 'admin_user', title: '王小明'),
    ]);
    await open(tester, api, at: '/me');
    expect(find.textContaining('2 項'), findsOneWidget);
    await tap(tester, 'account-notifications');
    expect(find.textContaining('1 項'), findsOneWidget);
    expect(api.calls('GET', '/ai-changes'), hasLength(1));
  });

  Routes course(List<Map<String, dynamic>> changes, {String role = 'owner'}) => {
    ...courseRoutes(detail: courseDetail(role: role)),
    'GET /courses/c1/assignments': (o) async => json({
      'results': [
        for (final id in ['h1', 'h2', 'h3'])
          {'id': id, 'course_id': 'c1', 'title': '作業 $id', 'body': '', 'due_at': null, 'status': 'published', 'rev': 1, 'created_at': 1},
      ],
    }),
    'GET /courses/c1/activities': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    'GET /courses/c1/announcements': (o) async => json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0}),
    'GET /ai-changes': (o) async => json({'results': changes}),
    'PUT /ai-changes/dismissals': (o) async => FakeResponse(204, null),
  };

  testWidgets('a course is asked once for all its tabs; each tells about its own things and names a colleague', (tester) async {
    final api = await signedInApi(
      course([
        aiChangeJson('h', target: 'assignment', targetId: 'h1', title: '作業 h1', by: 'u9', byName: '陳助教'),
        aiChangeJson('x', target: 'grade', targetId: 's1', title: '王小明'),
      ]),
    );
    await open(tester, api, at: '/courses/c1/assignments', size: const Size(1280, 900));
    expect(api.calls('GET', '/ai-changes').single.queryParameters, {'course_id': 'c1'});
    expect(find.textContaining('1 項 · 陳助教最後修改於'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar-公告與討論')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ann-empty')), findsOneWidget);
    expect(find.byKey(_notice), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-作業與考試')));
    await tester.pumpAndSettle();
    expect(find.byKey(_notice), findsOneWidget);
    expect(api.calls('GET', '/ai-changes'), hasLength(1));

    // Pull to refresh asks again.
    await tester.fling(find.text('作業 h2'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/ai-changes'), hasLength(2));
  });

  testWidgets('a student is asked about only where their own changes can be', (tester) async {
    final api = await signedInApi(
      course([aiChangeJson('h', target: 'submission')], role: 'student'),
      me: meJson(role: 'student'),
    );
    await open(tester, api, at: '/courses/c1/announcements', size: const Size(1280, 900));
    expect(api.calls('GET', '/ai-changes'), isEmpty);
    await tester.tap(find.text('作業').first);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/ai-changes'), hasLength(1));
    expect(find.byKey(_notice), findsOneWidget);
  });

  testWidgets('the mark stays after the notice is closed, not after the change was taken back', (tester) async {
    final api = await signedInApi(
      course([
        aiChangeJson('1', target: 'assignment', targetId: 'h1', dismissed: true),
        aiChangeJson('2', target: 'assignment', targetId: 'h2', undoneAt: 1),
        aiChangeJson('3', target: 'grade', targetId: 'h3'),
      ]),
    );
    final semantics = tester.ensureSemantics();
    await open(tester, api, at: '/courses/c1/assignments');
    expect(find.byKey(_notice), findsNothing);
    expect(find.byKey(const ValueKey('ai-mark-h1')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-mark-h2')), findsNothing);
    expect(find.byKey(const ValueKey('ai-mark-h3')), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'透過 AI 工具（MCP）修改 · 2026-12-')), findsWidgets);
    semantics.dispose();
  });

  test('a question asked on the spot is marked as the activity it is', () async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /ai-changes': (o) async => json({
        'results': [aiChangeJson('l', target: 'live', targetId: 'a1', action: 'create')],
      }),
    });
    final c = ProviderContainer(overrides: api.overrides());
    addTearDown(c.dispose);
    c.listen(aiMarksProvider('c1'), (_, _) {});
    await c.read(aiChangesProvider('c1').notifier).ensure();
    expect(c.read(aiMarksProvider('c1')).keys, containsAll(['live:a1', 'activity:a1']));
  });

  test('a row inside another is marked by both ids', () async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /ai-changes': (o) async => json({
        'results': [aiChangeJson('g', target: 'grade', targetId: 's1', parentId: 'h1')],
      }),
    });
    final c = ProviderContainer(overrides: api.overrides());
    addTearDown(c.dispose);
    c.listen(aiMarksProvider('c1'), (_, _) {});
    await c.read(aiChangesProvider('c1').notifier).ensure();
    expect(c.read(aiMarksProvider('c1')).keys, ['grade:h1/s1']);
  });

  group('with real fonts', () {
    setUpAll(loadLayoutFonts);
    for (final lang in [LanguagePref.zhTw, LanguagePref.en]) {
      testWidgets('the list and both questions fit a small phone with large text ($lang)', (tester) async {
        final api = await timetable([
          aiChangeJson(
            'a',
            title: 'Introduction to Quantitative Research Methods ${'長' * 60}',
            by: 'x',
            byName: 'Alexandra Montgomery-Fitzgerald',
            fields: [
              ..._moved,
              {'field': 'body', 'before': '文字' * 300, 'after': null},
            ],
          ),
          aiChangeJson('b', action: 'delete', canUndo: false),
        ]);
        api.language = lang;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(844, 390), 1.5), (const Size(1440, 900), 1.0)]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          // During a class: the day list's "In progress" has to fit as well.
          await open(tester, api, size: size);
          await tap(tester, 'ai-notice-open');
          await tap(tester, 'ai-undo-a');
          expect(find.byKey(const ValueKey('ai-undo-dialog')), findsOneWidget);
          await tester.tapAt(const Offset(2, 2));
          await tester.pumpAndSettle();
          await tap(tester, 'ai-changes-dismiss');
          expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });
}
