import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/core/time/region_terms.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/timetable/timetable_terms.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

int _utc(int y, int m, int d, [int h = 0]) => DateTime.utc(y, m, d, h).millisecondsSinceEpoch;

/// Local midnight in Taipei and (standard or summer time) in New York.
int _tw(int y, int m, int d) => _utc(y, m, d) - 8 * 3600000;
int _ny(int y, int m, int d, {bool summer = false}) => _utc(y, m, d, summer ? 4 : 5);

final _tw1151 = (_tw(2026, 8, 1), _tw(2027, 2, 1));
final _tw1152 = (_tw(2027, 2, 1), _tw(2027, 8, 1));
final _tw1142 = (_tw(2026, 2, 1), _tw(2026, 8, 1));
final _fall26 = (_ny(2026, 8, 1, summer: true), _ny(2027, 1, 1));
final _spring27 = (_ny(2027, 1, 1), _ny(2027, 8, 1, summer: true));

Map<String, Object> _t(String code, (int, int) at) => {'code': code, 'starts_at': at.$1, 'ends_at': at.$2};

/// `terms` of `GET /config` from August to December 2026.
final _calendarJson = [
  {'id': 'tw', 'current': _t('115-1', _tw1151), 'next': _t('115-2', _tw1152)},
  {'id': 'us', 'current': _t('Fall 2026', _fall26), 'next': _t('Spring 2027', _spring27)},
];
final _calendars = [for (final r in _calendarJson) RegionTerms.fromJson(r)];

/// A course with a class on Monday, periods 1–2.
Map<String, dynamic> _course(
  String id, {
  String? semester,
  (int?, int?) at = (null, null),
  String region = 'tw',
  String mode = 'term',
  int? archivedAt,
}) => {
  ...courseSummary(id, '課-$id', role: 'student', semester: semester),
  'region': region,
  'starts_at': at.$1,
  'ends_at': at.$2,
  'date_mode': mode,
  'archived_at': archivedAt,
  'meetings': [meetingJson('m-$id', 1, 0, 1)],
  'periods': periodTable(),
};

final _now1151 = _course('now', semester: '115-1', at: _tw1151);
final _next1152 = _course('next', semester: '115-2', at: _tw1152);
final _old1142 = _course('old', semester: '114-2', at: _tw1142, archivedAt: 5);

TimetableTerms _terms(
  List<Map<String, dynamic>> courses,
  int nowMs, {
  List<Map<String, dynamic>> archived = const [],
  List<RegionTerms>? calendars,
}) => TimetableTerms.of(
  [for (final c in courses) CourseSummary.fromJson(c)],
  nowMs: nowMs,
  calendars: calendars ?? _calendars,
  archived: [for (final c in archived) CourseSummary.fromJson(c)],
);

String? _code(TimetableTerm? t) => t?.name.semester;

/// Whose week the course is on: any of c(urrent), n(ext).
String _on(Map<String, dynamic> course, int nowMs, {List<Map<String, dynamic>> among = const []}) {
  final t = _terms([course, ...among], nowMs);
  final c = CourseSummary.fromJson(course);
  return [if (t.current.shows(c, nowMs)) 'c', if (t.next?.shows(c, nowMs) ?? false) 'n'].join();
}

/// Monday 2026-11-23 10:30 in Taipei: ten weeks before 115-2.
final _november = DateTime.utc(2026, 11, 23, 2, 30);

/// Monday 2026-12-21 10:30: 42 days before it.
final _december = DateTime.utc(2026, 12, 21, 2, 30);

Finder _key(String k) => find.byKey(ValueKey(k));

Future<(FakeApi, ProviderContainer)> _open(
  WidgetTester tester,
  List<Map<String, dynamic>> courses, {
  DateTime Function()? clock,
  Future<FakeResponse> Function()? archived,
  Size size = const Size(390, 844),
  LanguagePref language = LanguagePref.zhTw,
  List<Object>? personal,
}) async {
  final api = await signedInApi({
    ...courseRoutes(),
    'GET /courses': (o) async => o.queryParameters['archived'] == 'true'
        ? await (archived?.call() ?? Future.value(json({'results': <Object>[]})))
        : json({'results': courses}),
    if (personal != null) 'GET /me/timetable': (o) async => json({'entries': personal, 'results': personal}),
  }, me: meJson(role: 'student'));
  api.language = language;
  final c = await bootApp(
    tester,
    api,
    location: '/timetable',
    size: size,
    config: AppConfig.fromJson({'terms': _calendarJson}),
    extra: [clockProvider.overrideWithValue(clock ?? () => _december)],
  );
  return (api, c);
}

int _archivedCalls(FakeApi api) => api.calls('GET', '/courses').where((r) => r.queryParameters['archived'] == 'true').length;

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.tap(_key('timetable-term'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initializeDateFormatting);
  group('terms', () {
    test("Taiwan's: the term turns at local midnight of the first day, breaks belong to the term before", () {
      for (final (at, current, next) in [
        (_tw1151.$1, '115-1', '115-2'),
        (_tw(2027, 1, 25), '115-1', '115-2'), // winter break
        (_tw1152.$1 - 1, '115-1', '115-2'),
      ]) {
        final t = _terms([], at);
        expect((_code(t.current), _code(t.next)), (current, next));
      }
      // The app stayed open into the next term: the calendar it has names it, and nothing after it yet.
      final t = _terms([], _tw1152.$1);
      expect((_code(t.current), t.next), ('115-2', null));
    });

    test("the United States', for someone whose courses are there; the majority decides, then the id", () {
      final fall = _course('f', semester: 'Fall 2026', at: _fall26, region: 'us');
      expect(_code(_terms([fall], _ny(2026, 12, 31)).current), 'Fall 2026');
      expect(_code(_terms([fall], _ny(2027, 1, 1) - 1).current), 'Fall 2026');
      expect(_code(_terms([fall], _ny(2027, 1, 1)).current), 'Spring 2027');
      final november = _november.millisecondsSinceEpoch;
      expect(_code(_terms([fall, _now1151], november).current), '115-1');
      expect(_code(_terms([_now1151, fall], november).current), '115-1');
      expect(
        _code(
          _terms([
            _now1151,
            fall,
            {...fall, 'id': 'f2'},
          ], november).current,
        ),
        'Fall 2026',
      );
      expect(_code(_terms([], november).current), '115-1');
      // Only a course with no end: its region still tells.
      expect(_code(_terms([_course('o', mode: 'open', region: 'us')], november).current), 'Fall 2026');
    });

    test('without calendars (an older server): from the courses; with none of them, unnamed', () {
      final at = _november.millisecondsSinceEpoch;
      final t = _terms([_now1151, _next1152], at, calendars: const []);
      expect((_code(t.current), _code(t.next)), ('115-1', '115-2'));
      final none = _terms([_course('x')], at, calendars: const []);
      expect((_code(none.current), none.next, none.past.length), (null, null, 0));
      expect(none.current.label(lookupAppLocalizations(const Locale('zh'))), '本學期');
    });

    test('the next term is offered from 45 days before it, or once a course is in it', () {
      const day = Duration.millisecondsPerDay;
      expect(_terms([_now1151], _tw1152.$1 - 45 * day - 1).offersNext, isFalse);
      expect(_terms([_now1151], _tw1152.$1 - 45 * day).offersNext, isTrue);
      final november = _november.millisecondsSinceEpoch;
      final t = _terms([_now1151, _next1152], november);
      expect((t.nextIsNear, t.nextHasCourse, t.offersNext), (false, true, true));
      // An open course is in every next term, so it offers none.
      expect(_terms([_course('o', mode: 'open')], november).offersNext, isFalse);
    });

    test('which week a course is on', () {
      final at = _november.millisecondsSinceEpoch;
      expect(_on(_now1151, at), 'c');
      expect(_on(_next1152, at), 'n');
      expect(_on(_course('x'), at), 'c'); // its semester names no term
      // Dates of its own: every term they touch; begun or not, but not once over.
      Map<String, dynamic> range(int from, int to) => _course('r', mode: 'range', at: (from, to));
      expect(_on(range(_tw(2026, 9, 1), _tw(2027, 1, 1)), at), 'c');
      expect(_on(range(_tw(2026, 12, 20), _tw(2027, 1, 1)), at), 'c');
      expect(_on(range(_tw(2027, 1, 20), _tw(2027, 2, 10)), at), 'cn');
      expect(_on(range(_tw(2026, 9, 1), _tw1152.$1), at), 'c'); // its last day is the term's
      expect(_on(range(_tw1152.$1, _tw(2027, 3, 1)), at), 'n');
      expect(_on(range(_tw(2026, 9, 1), _tw(2026, 10, 1)), at), '');
      expect(_on(range(_tw(2027, 9, 1), _tw(2027, 10, 1)), at), '');
      // No end: from the start on.
      expect(_on(_course('o', mode: 'open'), at), 'cn');
      expect(_on(_course('o', mode: 'open', at: (_tw(2027, 3, 1), null)), at), 'n');
      expect(_on(_course('o', mode: 'open', at: (_tw(2027, 9, 1), null)), at), '');
    });

    test("another region's term: the week most of it is in, and always the current one while it runs", () {
      final spring = _course('s', semester: 'Spring 2027', at: _spring27, region: 'us');
      // Two Taiwanese courses keep the switcher on Taiwan's terms.
      final among = [_now1151, _next1152];
      expect(_on(spring, _tw(2026, 12, 20), among: among), 'n');
      expect(_on(spring, _tw(2027, 1, 15), among: among), 'cn');
      expect(_on(spring, _tw(2027, 2, 15), among: among), 'c');
    });

    test('past terms: newest first, one entry per term, what no term covers under its own name', () {
      final at = _november.millisecondsSinceEpoch;
      final spring26 = _course(
        's',
        semester: 'Spring 2026',
        at: (_ny(2026, 1, 1), _ny(2026, 8, 1, summer: true)),
        region: 'us',
        archivedAt: 1,
      );
      final t = _terms(
        [_now1151, _course('u', semester: '114-1', at: (_tw(2025, 8, 1), _tw(2026, 2, 1)))],
        at,
        archived: [
          _course('sync', semester: '1142', at: _tw1142, archivedAt: 1),
          _old1142,
          spring26,
          _course('camp', mode: 'range', at: (_tw(2024, 7, 1), _tw(2024, 7, 6)), archivedAt: 1),
          _course('in', mode: 'range', at: (_tw(2026, 3, 1), _tw(2026, 3, 6)), archivedAt: 1),
          _course('open', mode: 'open', archivedAt: 1),
          _course('early', semester: '115-1', at: _tw1151, archivedAt: 1),
          {..._course('empty', semester: '113-1', at: (_tw(2024, 8, 1), _tw(2025, 2, 1)), archivedAt: 1), 'meetings': <Object>[]},
        ],
      );
      final zh = lookupAppLocalizations(const Locale('zh'));
      expect([for (final p in t.past) p.name.semester ?? p.label(zh)], ['114-2', '114-1', '2024/7/1 – 2024/7/5']);
      expect(t.past.first.shows(CourseSummary.fromJson(spring26), at), isTrue);
    });
  });

  testWidgets('the current term is named; nothing else is asked of the server', (tester) async {
    final (api, _) = await _open(tester, [_now1151], clock: () => _november);
    expect(find.text('115-1（本學期）'), findsOneWidget);
    expect(_key('timetable-next-dot'), findsNothing);
    expect(api.calls('GET', '/courses'), hasLength(1));
    expect(api.calls('GET', '/courses/terms'), isEmpty);
    await tester.tap(_key('timetable-term'));
    await tester.pumpAndSettle();
    expect(find.text('115-2（下學期）'), findsNothing);
    expect(find.text('以前的學期'), findsOneWidget);
  });

  testWidgets(
    'near the next term with a course in it: a dot by the term says so, and its week opens from the list, with no today and nothing to add',
    (tester) async {
      final (api, _) = await _open(tester, [_now1151, _next1152, _course('open', mode: 'open')]);
      expect(find.text('課-now'), findsOneWidget);
      expect(find.text('課-next'), findsNothing);
      expect(_key('timetable-now-line'), findsOneWidget);
      expect(_key('timetable-next-dot'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('下學期 115-2 的課表')), findsOneWidget);
      await _choose(tester, '115-2（下學期）');
      expect(find.text('115-2（下學期）'), findsOneWidget);
      expect(find.text('課-now'), findsNothing);
      expect(find.text('課-next'), findsOneWidget);
      expect(find.text('課-open'), findsOneWidget);
      for (final k in ['timetable-now-line', 'timetable-now', 'timetable-today-wash', 'timetable-add-personal', 'timetable-next-dot']) {
        expect(_key(k), findsNothing, reason: k);
      }
      // The day list too: nothing in progress.
      await tester.tap(_key('timetable-toggle-view'));
      await tester.pumpAndSettle();
      expect(find.text('課-next'), findsOneWidget);
      expect(find.text('進行中'), findsNothing);
      await _choose(tester, '115-1（本學期）');
      expect(find.text('課-now'), findsOneWidget);
      expect(_archivedCalls(api), 0);
    },
  );

  testWidgets('near the next term with no course in it: in the switcher only, with its own empty text', (tester) async {
    await _open(tester, [_now1151]);
    expect(_key('timetable-next-dot'), findsNothing);
    await _choose(tester, '115-2（下學期）');
    expect(find.text('這個學期的課程沒有上課時間'), findsOneWidget);
    expect(_key('timetable-empty-add'), findsNothing);
  });

  testWidgets('the default follows the term, also when the next one was picked', (tester) async {
    for (final pick in [false, true]) {
      var now = DateTime.fromMillisecondsSinceEpoch(_tw1152.$1 - 60000);
      await _open(tester, [_now1151, _next1152], clock: () => now);
      if (pick) await _choose(tester, '115-2（下學期）');
      now = DateTime.fromMillisecondsSinceEpoch(_tw1152.$1);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('115-2（本學期）'), findsOneWidget);
      expect(find.text('課-next'), findsOneWidget);
      expect(_key('timetable-add-personal'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('past terms: the archive is read once, on the first pick', (tester) async {
    final (api, _) = await _open(
      tester,
      [_now1151],
      archived: () async => json({
        'results': [_old1142],
      }),
    );
    expect(_archivedCalls(api), 0);
    await _choose(tester, '以前的學期');
    expect(find.text('114-2'), findsOneWidget);
    expect(find.text('課-old'), findsOneWidget);
    expect(find.text('課-now'), findsNothing);
    await _choose(tester, '115-1（本學期）');
    expect(find.text('課-old'), findsNothing);
    await _choose(tester, '114-2');
    expect(find.text('課-old'), findsOneWidget);
    expect(_archivedCalls(api), 1);
  });

  testWidgets('a course archived between the two answers is on the past week once', (tester) async {
    await _open(
      tester,
      [
        _now1151,
        {..._old1142, 'archived_at': null},
      ],
      archived: () async => json({
        'results': [_old1142],
      }),
    );
    await _choose(tester, '114-2');
    expect(find.text('課-old'), findsOneWidget);
  });

  testWidgets('past terms: a failure waits for the retry button; none at all says so', (tester) async {
    var up = false;
    final (api, _) = await _open(tester, [
      _now1151,
    ], archived: () async => up ? json({'results': <Object>[]}) : FakeResponse.error(500, 'common.errInternal'));
    await _choose(tester, '以前的學期');
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    final failed = _archivedCalls(api);
    expect(find.text('重試'), findsOneWidget);
    up = true;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('以前的學期沒有課程'), findsOneWidget);
    expect(_archivedCalls(api), failed + 1);
    // The way back stays.
    await _choose(tester, '115-1（本學期）');
    expect(find.text('課-now'), findsOneWidget);
  });

  testWidgets('a course that begins later this term is on its week with its dates, never in progress', (tester) async {
    final later = _course('later', mode: 'range', at: (_tw(2027, 1, 4), _tw(2027, 1, 16)));
    // 08:30 on Monday, inside its class time.
    await _open(tester, [later], clock: () => DateTime.utc(2026, 12, 21, 0, 30));
    expect(find.bySemanticsLabel(RegExp('課-later.*2027/1/4 – 2027/1/15')), findsOneWidget);
    // Seen on the block too.
    expect(tester.widget<Text>(_key('timetable-owner-later-m-later')).data, '2027/1/4 – 2027/1/15');
    await tester.tap(_key('timetable-block-later-m-later'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(_key('timetable-details-dates')).data, '2027/1/4 – 2027/1/15');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(_key('timetable-toggle-view'));
    await tester.pumpAndSettle();
    expect(find.text('2027/1/4 – 2027/1/15'), findsOneWidget);
    expect(find.text('進行中'), findsNothing);
  });

  for (final language in [LanguagePref.zhTw, LanguagePref.en]) {
    for (final (size, scale) in [
      (const Size(320, 640), 1.0),
      (const Size(320, 640), 2.0),
      (const Size(820, 1180), 1.0),
      (const Size(1280, 900), 1.0),
    ]) {
      testWidgets('fits ${size.width.toInt()} px, ${language.name}, text x$scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _open(tester, [_now1151, _next1152], size: size, language: language);
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(_key('timetable-term'));
        final dot = tester.getRect(_key('timetable-next-dot'));
        expect(bar.left >= 0 && bar.right <= size.width && dot.right <= size.width, isTrue);
        // Phone: the wide layouts' navigation rail has its own contrast.
        if (scale == 1 && size.width < 600) {
          // The week opens scrolled to the coming class: at the top no class is cut off by the head.
          await tester.drag(_key('timetable-week-scroll'), const Offset(0, 600));
          await tester.pumpAndSettle();
          // The contrast check counts pixels: the test font draws English as solid squares, but Linux has no Chinese font and
          // draws hairline boxes, whose colour is not the text's. The colours are the same in both languages.
          if (language == LanguagePref.en) await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        }
        await tester.tap(_key('timetable-term'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // The list opens at the title, also on a wide page.
        final option = tester.getRect(find.text(language == LanguagePref.en ? 'Earlier terms' : '以前的學期'));
        expect(option.left - bar.left, inInclusiveRange(-8, 48));
      });
    }
  }

  testWidgets('screen reader: the switcher says what it is and what it shows', (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester, [_now1151]);
    final said = tester.getSemantics(_key('timetable-term')).getSemanticsData();
    expect(said.label, matches(RegExp(r'課表學期,\s+115-1（本學期）')));
    expect(said.flagsCollection.isButton, isTrue);
    handle.dispose();
  });
}
