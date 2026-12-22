import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/core/time/region_terms.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

import '../../a11y/accessibility_test.dart' show expectAccessible;
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// 2026-12-15 12:00 in Taipei.
final _now = DateTime.utc(2026, 12, 15, 4);

int _ms(int y, int m, int d, [int h = 0]) => DateTime.utc(y, m, d, h).millisecondsSinceEpoch;

/// 2026-12-20 to 2027-01-10 (the last day) in Taipei.
final _range = {
  ...courseDetail(),
  'semester': null,
  'date_mode': 'range',
  'starts_at': _ms(2026, 12, 19, 16),
  'ends_at': _ms(2027, 1, 10, 16),
};

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _mode(WidgetTester tester, String label) async {
  await _tap(tester, _key('course-date-mode'));
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, String field, int day) async {
  await _tap(tester, _key(field));
  await _tap(tester, _key('date-day-$day'));
  await _tap(tester, _key('date-ok'));
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('儲存'));
  await pumpFrames(tester);
}

/// The create form, open; what is posted ends up in [sent].
Future<FakeApi> _create(
  WidgetTester tester,
  List<Map<String, dynamic>> sent, {
  FakeResponse Function()? answer,
  Size size = const Size(390, 844),
  LanguagePref? language,
  AppConfig config = testConfig,
}) async {
  final api = await signedInApi(
    {
      ...courseRoutes(),
      'POST /courses': (o) async {
        sent.add(bodyOf(o));
        return answer?.call() ?? json(courseDetail(), 201);
      },
    },
    me: {
      ...meJson(),
      'dismissed_hints': ['onboarding'],
    },
  );
  if (language != null) api.language = language;
  await bootApp(tester, api, location: '/courses', size: size, config: config, extra: [clockProvider.overrideWithValue(() => _now)]);
  await _tap(tester, _key('empty-create-course'));
  await tester.enterText(_key('course-title'), 'Calculus');
  return api;
}

/// The edit form of [detail], open on its settings page.
Future<void> _edit(WidgetTester tester, Map<String, dynamic> detail, List<Map<String, dynamic>> sent) async {
  final api = await signedInApi({
    ...courseRoutes(detail: detail),
    'PATCH /courses/c1': (o) async {
      sent.add(bodyOf(o));
      return json(detail);
    },
  });
  await bootApp(
    tester,
    api,
    location: '/courses/c1/settings',
    size: const Size(390, 1600),
    extra: [clockProvider.overrideWithValue(() => _now)],
  );
  await _tap(tester, _key('edit-course'));
}

void main() {
  setUpAll(initializeDateFormatting);
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  group("a course's days are its region's, whatever the device's zone and with or without daylight saving time", () {
    // Local midnight of the day, as an instant.
    for (final (region, ms, day) in [
      ('tw', _ms(2026, 8, 31, 16), DateTime.utc(2026, 9)),
      ('jp', _ms(2026, 8, 31, 15), DateTime.utc(2026, 9)),
      ('us', _ms(2026, 9, 1, 4), DateTime.utc(2026, 9)), // EDT
      ('us', _ms(2026, 12, 1, 5), DateTime.utc(2026, 12)), // EST
      ('uk', _ms(2026, 6, 30, 23), DateTime.utc(2026, 7)), // BST
      ('uk', _ms(2027, 1, 1), DateTime.utc(2027)), // GMT
      ('au', _ms(2026, 12, 31, 13), DateTime.utc(2027)), // AEDT
      ('au', _ms(2026, 6, 30, 14), DateTime.utc(2026, 7)), // AEST
      (null, _ms(2026, 8, 31, 16), DateTime.utc(2026, 9)),
    ]) {
      test('$region $day', () => expect(regionDay(region, ms), day));
    }

    test('the last day is the day before ends_at', () {
      final d = CourseSummary.fromJson({...courseSummary('c1', 'C', semester: null), ..._range, 'role': 'owner'}).dates;
      expect(d, CourseDates.range(DateTime(2026, 12, 20), DateTime(2027, 1, 10)));
      expect(d.text(zh), '2026/12/20 – 2027/1/10');
      expect(d.text(en), '12/20/2026 – 1/10/2027');
      // 1 September to 1 November 2026 in New York: daylight saving time ends on the last day.
      final us = CourseDates.of(mode: CourseDateMode.range, region: 'us', startsAt: _ms(2026, 9, 1, 4), endsAt: _ms(2026, 11, 2, 5));
      expect(us.text(zh), '2026/9/1 – 2026/11/1');
    });

    test('today', () {
      expect(regionToday('tw', _ms(2026, 12, 15, 17)), DateTime.utc(2026, 12, 16));
      expect(regionToday('us', _ms(2026, 12, 15, 3)), DateTime.utc(2026, 12, 14));
    });
  });

  test('no end, a term, and an older server without date_mode', () {
    expect(const CourseDates.open(null).text(zh), '無限期');
    expect(CourseDates.open(DateTime(2026, 9)).text(zh), '2026/9/1 起，無限期');
    expect(const CourseDates.term('115-1').text(zh), '115-1');
    expect(const CourseDates.term(null).text(zh), isNull);
    expect(CourseSummary.fromJson(courseSummary('c1', 'C')).dateMode, CourseDateMode.term);
    expect(CourseDetail.fromJson(courseDetail()).dates, const CourseDates.term('114-1'));
  });

  testWidgets('create with custom dates: both are asked for, the end is not before the start, whole mode sent', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _create(tester, sent);
    await _mode(tester, '自訂日期');
    expect(_key('course-semester'), findsNothing);
    expect(find.text('日期以這個地區的時間計算'), findsOneWidget);
    await _save(tester);
    expect(find.text('請選擇日期'), findsNWidgets(2));
    expect(sent, isEmpty);
    await _pick(tester, 'course-start-date', 20);
    // The end picker opens on the start: earlier days are off.
    await _pick(tester, 'course-end-date', 18);
    expect(find.text('2026/12/20'), findsNWidgets(2));
    await _pick(tester, 'course-end-date', 24);
    // A later start than the end is refused before sending.
    await _pick(tester, 'course-start-date', 28);
    await _save(tester);
    expect(find.text('結束日期不能早於開始日期'), findsOneWidget);
    expect(sent, isEmpty);
    await _pick(tester, 'course-start-date', 20);
    await _save(tester);
    expect(sent, [
      {'title': 'Calculus', 'date_mode': 'range', 'start_date': '2026-12-20', 'end_date': '2026-12-24'},
    ]);
  });

  testWidgets('create with no end: the archive rule is told, the start is optional and can be cleared', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _create(tester, sent);
    await _mode(tester, '無限期');
    expect(find.text('一年沒有活動會自動封存'), findsOneWidget);
    expect(_key('course-end-date'), findsNothing);
    await _pick(tester, 'course-start-date', 20);
    expect(find.text('2026/12/20'), findsOneWidget);
    await _tap(tester, find.descendant(of: _key('course-start-date'), matching: find.byIcon(AppIcons.x)));
    expect(find.text('2026/12/20'), findsNothing);
    await _save(tester);
    expect(sent, [
      {'title': 'Calculus', 'date_mode': 'open', 'start_date': null},
    ]);
  });

  testWidgets("the server's answer shows on its field", (tester) async {
    for (final (field, code, text) in [
      ('start_date', 'dateTooFar', zh.v_courses_validation_dateTooFar),
      ('date_mode', 'dateModeInvalid', zh.v_courses_validation_dateModeInvalid),
    ]) {
      final error = {
        'code': 'common.errValidation',
        'message': 'x',
        'fields': {field: 'courses.validation.$code'},
      };
      await _create(tester, [], answer: () => json({'error': error}, 400));
      await _mode(tester, '無限期');
      await _save(tester);
      expect(find.text(text), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a server that only knows terms (no COURSE_IDLE_DAYS): no choice', (tester) async {
    await _create(tester, [], config: AppConfig.fromJson(const {'turnstile_site_key': 'k'}));
    expect(_key('course-date-mode'), findsNothing);
    expect(_key('course-semester'), findsOneWidget);
  });

  testWidgets('edit: unchanged dates are not sent; a new day sends them all', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _edit(tester, _range, sent);
    expect(find.text('2027/1/10'), findsOneWidget);
    await _save(tester);
    expect(sent.single, {'rev': 3, 'title': '微積分', 'description': '每週二'});
    await _tap(tester, _key('edit-course'));
    await _pick(tester, 'course-end-date', 11);
    await _save(tester);
    expect(sent.last, {
      'rev': 3,
      'title': '微積分',
      'date_mode': 'range',
      'start_date': '2026-12-20',
      'end_date': '2027-01-11',
      'description': '每週二',
    });
  });

  testWidgets('edit: another region sends the same days again; back to a term says so', (tester) async {
    final sent = <Map<String, dynamic>>[];
    await _edit(tester, _range, sent);
    await _tap(tester, _key('course-region'));
    await tester.tap(find.text('美國（Fall 2026）').last);
    await tester.pumpAndSettle();
    await _save(tester);
    expect(sent.single, {
      'rev': 3,
      'title': '微積分',
      'region': 'us',
      'date_mode': 'range',
      'start_date': '2026-12-20',
      'end_date': '2027-01-10',
      'description': '每週二',
    });
    await _tap(tester, _key('edit-course'));
    await _mode(tester, '學期');
    await _save(tester);
    expect(sent.last, {'rev': 3, 'title': '微積分', 'date_mode': 'term', 'description': '每週二'});
  });

  testWidgets('a school-managed course stays with terms', (tester) async {
    await _edit(tester, {...courseDetail(), 'school_managed': true}, []);
    expect(find.text(zh.v_courses_validation_dateModeManaged), findsOneWidget);
    await _tap(tester, _key('course-date-mode'));
    expect(find.text('自訂日期'), findsNothing);
  });

  testWidgets('list and settings show the days, or that there is no end', (tester) async {
    final api = await signedInApi(
      courseRoutes(
        list: [
          {...courseSummary('c1', '讀書會', semester: null), 'date_mode': 'open'},
          {..._range, 'id': 'c2', 'title': '工作坊'},
        ],
        detail: _range,
      ),
    );
    await bootApp(tester, api, location: '/courses');
    expect(find.text('無限期'), findsOneWidget);
    expect(find.text('2026/12/20 – 2027/1/10'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(390, 1600));
    expect(tester.widget<Text>(_key('course-dates')).data, '2026/12/20 – 2027/1/10');
  });

  for (final language in [LanguagePref.zhTw, LanguagePref.en]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('the form fits 320 px (${language.name}, text x$scale) in every mode', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final l10n = language == LanguagePref.en ? en : zh;
        await _create(tester, [], size: const Size(320, 640), language: language);
        for (final mode in [l10n.courseDateModeRange, l10n.courseDateModeOpen]) {
          await _mode(tester, mode);
          await _tap(tester, _key('course-start-date'));
          expect(tester.takeException(), isNull);
          await _tap(tester, _key('date-ok'));
        }
        if (scale == 1) await expectAccessible(tester);
      });
    }
  }
}
