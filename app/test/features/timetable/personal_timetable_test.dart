import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);

Map<String, dynamic> entryJson(String id, String title, int weekday, int from, int to) => {
  ...meetingJson(id, weekday, from, to),
  'title': title,
  'teacher': null,
};

Map<String, dynamic> versionJson(String id, Map<String, dynamic> entry, String action) => {
  ...entry,
  'id': id,
  'entry_id': entry['id'],
  'action': action,
  'removed_at': mondayMorning.millisecondsSinceEpoch,
  'restorable_until': mondayMorning.add(const Duration(days: 30)).millisecondsSinceEpoch,
};

void main() {
  late List<Map<String, dynamic>> saved;
  setUp(() => saved = [entryJson('p1', '社團活動', 1, 2, 3)]);

  Future<FakeApi> open(WidgetTester tester, [Routes more = const {}]) async {
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': saved}),
      ...more,
    });
    await bootApp(
      tester,
      api,
      location: '/timetable',
      size: const Size(1280, 900),
      extra: [clockProvider.overrideWithValue(() => mondayMorning)],
    );
    return api;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester) async {
    await tester.tap(find.text('社團活動'));
    await tester.pumpAndSettle();
    await tap(tester, 'timetable-edit-entry');
  }

  /// Lets the toasts go.
  Future<void> settle(WidgetTester tester) => tester.pumpAndSettle(const Duration(seconds: 10));

  testWidgets('a hand-added class shows in the week; adding one sends only that one', (tester) async {
    final api = await open(tester, {
      'POST /me/timetable/entries': (o) async {
        final made = entryJson('p2', '通識音樂', 3, 4, 5);
        saved = [...saved, made];
        return json(made, 201);
      },
    });
    // No courses at all, but the own class keeps the grid (not the empty state).
    expect(find.byKey(const ValueKey('timetable-empty')), findsNothing);
    expect(find.text('社團活動'), findsOneWidget);

    await tap(tester, 'timetable-add-personal');
    await tester.enterText(find.byKey(const ValueKey('personal-title')), '通識音樂');
    await tester.pump();
    expect(tester.widget<UButton>(find.byKey(const ValueKey('personal-save'))).onPressed, isNotNull, reason: 'save enabled');
    await tap(tester, 'personal-save');
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);
    final sent = bodyOf(api.calls('POST', '/me/timetable/entries').single);
    expect(sent['title'], '通識音樂');
    expect(sent, isNot(contains('entries')));
    expect(find.text('通識音樂'), findsOneWidget);
  });

  testWidgets('tapping a hand-added class shows its details like a course, with edit; delete says it can come back', (tester) async {
    final api = await open(tester, {
      'DELETE /me/timetable/entries/p1': (o) async {
        saved = [];
        return const FakeResponse(204);
      },
    });
    await tester.tap(find.text('社團活動'));
    await tester.pumpAndSettle();
    // Details first (name, time, room), the same sheet a course shows: edit instead of open course.
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-open-course')), findsNothing);
    await tap(tester, 'timetable-edit-entry');
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsOneWidget);
    await tap(tester, 'personal-delete');
    expect(find.textContaining('30 天'), findsOneWidget);
    await tap(tester, 'confirm-ok');
    expect(api.calls('DELETE', '/me/timetable/entries/p1'), hasLength(1));
    expect(find.text('社團活動'), findsNothing);
    await settle(tester);
  });

  testWidgets('an edit is sent to that class alone', (tester) async {
    final api = await open(tester, {
      'PUT /me/timetable/entries/p1': (o) async {
        saved = [entryJson('p1', '社團會議', 1, 2, 3)];
        return json(saved.single);
      },
    });
    await edit(tester);
    await tester.enterText(find.byKey(const ValueKey('personal-title')), '社團會議');
    await tester.pump();
    await tap(tester, 'personal-save');
    expect(bodyOf(api.calls('PUT', '/me/timetable/entries/p1').single)['title'], '社團會議');
    expect(find.text('社團會議'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('a class deleted elsewhere meanwhile: the dialog closes and the week is read again', (tester) async {
    final api = await open(tester, {
      'PUT /me/timetable/entries/p1': (o) async {
        saved = [];
        return FakeResponse.error(404, 'common.errNotFound');
      },
    });
    await edit(tester);
    await tester.enterText(find.byKey(const ValueKey('personal-title')), '社團會議');
    await tester.pump();
    await tap(tester, 'personal-save');
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);
    expect(api.calls('GET', '/me/timetable'), hasLength(2));
    expect(find.text('社團活動'), findsNothing);
    await settle(tester);
  });

  testWidgets('a refused time keeps the dialog and says why', (tester) async {
    await open(tester, {
      'PUT /me/timetable/entries/p1': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'period_from': 'courses.validation.meetingsOverlap'},
        },
      ),
    });
    await edit(tester);
    await tester.enterText(find.byKey(const ValueKey('personal-title')), '社團會議');
    await tester.pump();
    await tap(tester, 'personal-save');
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('personal-refused')), findsOneWidget);
  });

  testWidgets('deleted and edited classes: putting one back asks first', (tester) async {
    final old = entryJson('p9', '晨間瑜伽', 4, 1, 2);
    final api = await open(tester, {
      'GET /me/timetable/history': (o) async => json({
        'versions': [versionJson('v1', old, 'delete'), versionJson('v2', entryJson('p1', '社團迎新', 1, 2, 3), 'edit')],
      }),
      'POST /me/timetable/history/v1/restore': (o) async {
        saved = [...saved, old];
        return json(old);
      },
    });
    await tap(tester, 'timetable-history-open');
    expect(find.text('晨間瑜伽'), findsOneWidget);
    expect(find.text('社團迎新'), findsOneWidget);
    await tap(tester, 'timetable-restore-v1');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/me/timetable/history/v1/restore'), isEmpty);
    await tap(tester, 'timetable-restore-v1');
    await tap(tester, 'confirm-ok');
    expect(api.calls('POST', '/me/timetable/history/v1/restore'), hasLength(1));
    expect(find.byKey(const ValueKey('timetable-history')), findsNothing);
    expect(find.text('晨間瑜伽'), findsWidgets);
    await settle(tester);
  });

  testWidgets('a version past its days is said to be gone and leaves the list', (tester) async {
    var versions = [versionJson('v1', entryJson('p9', '晨間瑜伽', 4, 1, 2), 'delete')];
    await open(tester, {
      'GET /me/timetable/history': (o) async => json({'versions': versions}),
      'POST /me/timetable/history/v1/restore': (o) async {
        versions = [];
        return FakeResponse.error(404, 'common.errNotFound');
      },
    });
    await tap(tester, 'timetable-history-open');
    await tap(tester, 'timetable-restore-v1');
    await tap(tester, 'confirm-ok');
    expect(find.byKey(const ValueKey('timetable-history-empty')), findsOneWidget);
    await settle(tester);
  });

  testWidgets('with nothing left in the week, the empty state still leads to what was deleted', (tester) async {
    saved = [];
    await open(tester, {
      'GET /me/timetable/history': (o) async => json({'versions': <Object>[]}),
    });
    expect(find.byKey(const ValueKey('timetable-empty')), findsOneWidget);
    await tap(tester, 'timetable-empty-history');
    expect(find.byKey(const ValueKey('timetable-history')), findsOneWidget);
  });

  group('the history is offered only when something can be put back:', () {
    const button = ValueKey('timetable-history-open');
    const emptyButton = ValueKey('timetable-empty-history');
    Routes answering(bool Function() hasHistory) => {
      'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': saved, 'has_history': hasHistory()}),
    };

    testWidgets('not without it, in the week or in the empty state', (tester) async {
      await open(tester, answering(() => false));
      expect(find.byKey(const ValueKey('timetable-add-personal')), findsOneWidget);
      expect(find.byKey(button), findsNothing);
      await tester.pumpWidget(const SizedBox());
      saved = [];
      await open(tester, answering(() => false));
      expect(find.byKey(const ValueKey('timetable-empty-add')), findsOneWidget);
      expect(find.byKey(emptyButton), findsNothing);
    });

    testWidgets('with it, in the week and in the empty state', (tester) async {
      await open(tester, answering(() => true));
      expect(find.byKey(button), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      saved = [];
      await open(tester, answering(() => true));
      expect(find.byKey(emptyButton), findsOneWidget);
    });

    testWidgets('not while the classes could not be read', (tester) async {
      await open(tester, {'GET /me/timetable': (o) async => FakeResponse.error(500, 'common.errInternal')});
      expect(find.byKey(button), findsNothing);
      expect(find.byKey(emptyButton), findsNothing);
    });

    testWidgets('a deletion brings it at once, and putting the class back takes it away', (tester) async {
      var kept = false;
      final old = saved.single;
      await open(tester, {
        ...answering(() => kept),
        'DELETE /me/timetable/entries/p1': (o) async {
          saved = [];
          kept = true;
          return const FakeResponse(204);
        },
        'GET /me/timetable/history': (o) async => json({
          'versions': [versionJson('v1', old, 'delete')],
        }),
        'POST /me/timetable/history/v1/restore': (o) async {
          saved = [old];
          kept = false;
          return json(old);
        },
      });
      expect(find.byKey(button), findsNothing);
      await edit(tester);
      await tap(tester, 'personal-delete');
      await tap(tester, 'confirm-ok');
      await tap(tester, 'timetable-empty-history');
      await tap(tester, 'timetable-restore-v1');
      await tap(tester, 'confirm-ok');
      expect(find.text('社團活動'), findsOneWidget);
      expect(find.byKey(button), findsNothing);
      await settle(tester);
    });

    testWidgets('an edit brings it at once', (tester) async {
      var kept = false;
      await open(tester, {
        ...answering(() => kept),
        'PUT /me/timetable/entries/p1': (o) async {
          saved = [entryJson('p1', '社團會議', 1, 2, 3)];
          kept = true;
          return json(saved.single);
        },
      });
      expect(find.byKey(button), findsNothing);
      await edit(tester);
      await tester.enterText(find.byKey(const ValueKey('personal-title')), '社團會議');
      await tester.pump();
      await tap(tester, 'personal-save');
      expect(find.byKey(button), findsOneWidget);
      await settle(tester);
    });
  });

  group('with real fonts, a small phone and large text:', () {
    setUpAll(loadLayoutFonts);
    for (final lang in [LanguagePref.zhTw, LanguagePref.en]) {
      testWidgets('the history, its question and the empty state fit ($lang)', (tester) async {
        final long = {
          ...entryJson('p9', 'Introduction to Quantitative Research Methods 研究方法', 4, 1, 2),
          'location': 'Humanities and Social Sciences Building 1203',
          'teacher': 'Alexandra Montgomery-Fitzgerald',
        };
        final api = await signedInApi({
          ...courseRoutes(),
          'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': <Object>[]}),
          'GET /me/timetable/history': (o) async => json({
            'versions': [versionJson('v1', long, 'delete'), versionJson('v2', long, 'edit')],
          }),
        });
        api.language = lang;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(844, 390), 1.5), (const Size(1440, 900), 1.0)]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await bootApp(tester, api, location: '/timetable', size: size, extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
          await tester.ensureVisible(find.byKey(const ValueKey('timetable-empty-history')));
          await tester.pumpAndSettle();
          await tap(tester, 'timetable-empty-history');
          // The list builds its rows as they come into view.
          final sheet = find.descendant(of: find.byKey(const ValueKey('timetable-history')), matching: find.byType(Scrollable)).first;
          await tester.scrollUntilVisible(find.byKey(const ValueKey('timetable-restore-v2')), 100, scrollable: sheet);
          await tester.pumpAndSettle();
          await tap(tester, 'timetable-restore-v2');
          expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });
}
