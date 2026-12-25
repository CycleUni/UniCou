// Pages without a visible title (UPage.showTitle): whoever lands there cold still reads what the page is about, also when
// it fails or finds nothing, and the page keeps its name for the browser tab and screen readers.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/app_update_dialog.dart';
import 'package:unicou_app/shared/widgets/language_menu.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/page_name.dart';

final _down = FakeResponse.error(400, 'common.errValidation');
final _token = 'a' * 43;

const _profile = {
  'user_id': 'u9',
  'username': 'lin.wei',
  'display_name': '林同學',
  'relationship': 'none',
  'friend_requests_open': true,
  'timetable': null,
};

Map<String, Object?> _assignment(String title) => {
  'id': 'h1',
  'course_id': 'c1',
  'title': title,
  'body': '寫一篇心得',
  'due_at': 4102444800000,
  'status': 'published',
  'stored_status': 'published',
  'attachments': <Object>[],
  'created_at': 1,
  'updated_at': 1,
  'rev': 1,
};

void main() {
  Future<void> open(
    WidgetTester tester,
    Routes routes,
    String location, {
    required String name,
    required List<String> says,
    List<String> never = const [],
    bool student = false,
    Size size = const Size(390, 844),
  }) async {
    final semantics = tester.ensureSemantics();
    final api = await signedInApi({
      ...courseRoutes(detail: student ? courseDetail(role: 'student') : null),
      ...routes,
    }, me: student ? meJson(id: 's1', role: 'student') : null);
    await bootApp(
      tester,
      api,
      location: location,
      size: size,
      extra: [appUpdaterProvider.overrideWithValue(AppUpdater(web: true, reload: () {}))],
    );
    expectNamedNotShown(tester, name);
    for (final t in says) {
      expect(find.textContaining(t), findsWidgets, reason: t);
    }
    for (final t in never) {
      expect(find.text(t), findsNothing, reason: t);
    }
    semantics.dispose();
  }

  Map<String, Object?> set() => {
    'mine': false,
    'id': 's9',
    'title': '消費者行為重點',
    'item_count': 0,
    'updated_at': 1,
    'owner': {'id': 'u9', 'display_name': '林同學'},
    'items': <Object>[],
    'answered': <Object>[],
  };

  group('a shared question set', () {
    final link = '/shared-questions?key=$_token';
    testWidgets('says which set, whose it is and what can be done', (tester) async {
      await open(
        tester,
        {'POST /shared-question-sets/open': (o) async => json(set())},
        link,
        name: '分享的題目集',
        says: ['消費者行為重點', '林同學 分享', '存到我的題目集'],
        never: ['分享的題目集'],
      );
    });
    testWidgets('cannot be read: the error says of what', (tester) async {
      await open(tester, {'POST /shared-question-sets/open': (o) async => _down}, link, name: '分享的題目集', says: ['分享的題目集']);
    });
    testWidgets('no longer shared: says so', (tester) async {
      await open(
        tester,
        {'POST /shared-question-sets/open': (o) async => FakeResponse.error(404, 'qset.errShareNotFound')},
        link,
        name: '分享的題目集',
        says: ['此分享連結無效', '請向分享的人索取新的連結'],
      );
    });
  });

  group('an assignment', () {
    Routes routes() => {
      'GET /courses/c1/assignments': (o) async => json({
        'results': [_assignment('作業一')],
        'next_cursor': null,
      }),
      'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
    };
    for (final (where, size) in [('phone', const Size(390, 844)), ('wide window', const Size(1280, 900))]) {
      testWidgets('staff, $where: its own title, and a heading over the submissions', (tester) async {
        await open(tester, routes(), '/courses/c1/assignments/h1', name: '作業', says: ['作業一', '課程尚無學生'], size: size);
        expect(find.text('繳交狀況'), findsOneWidget);
        expect(tester.getTopLeft(find.text('作業一')).dy, lessThan(tester.getTopLeft(find.text('繳交狀況')).dy));
        // Beside each other in the head, as before.
        expect(find.byKey(const ValueKey('hw-edit')).hitTestable(), findsOneWidget);
        expect(find.byKey(const ValueKey('hw-delete')).hitTestable(), findsOneWidget);
      });
    }
    testWidgets('cannot be read: the error says of what', (tester) async {
      await open(tester, {'GET /courses/c1/assignments': (o) async => _down}, '/courses/c1/assignments/h1', name: '作業', says: ['作業']);
      expect(find.byKey(const ValueKey('error-subject')), findsOneWidget);
    });
  });

  group('setting up a new course', () {
    for (final (where, size) in [('phone', const Size(390, 700)), ('wide window', const Size(1280, 500))]) {
      testWidgets('$where: says which course, also scrolled to the end, that it was created and the steps', (tester) async {
        final course = '${courseDetail()['title']}';
        final semantics = tester.ensureSemantics();
        final api = await signedInApi(courseRoutes());
        await bootApp(tester, api, location: '/courses/c1/setup', size: size);
        final inHead = find.descendant(of: find.byType(UTopBar), matching: find.text(course));
        void named() {
          expect(inHead.hitTestable(), findsOneWidget);
          final headings = find.semantics.byPredicate((n) => n.flagsCollection.isHeader && n.label == course).evaluate();
          expect(headings, hasLength(1));
          expect(find.byKey(const ValueKey('setup-skip')).hitTestable(), findsOneWidget);
        }

        named();
        expect(find.text(course), findsOneWidget);
        expect(find.text('設定新課程'), findsNothing);
        expect(find.textContaining('課程已建立'), findsOneWidget);
        expect(find.textContaining('選擇上課時間'), findsWidgets);
        expect(UDocumentTitle.current, '設定新課程 · UniCou');

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('setup-done')),
          300,
          scrollable: find.descendant(of: find.byKey(const ValueKey('course-setup')), matching: find.byType(Scrollable)).first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('課程已建立').hitTestable(), findsNothing);
        named();
        semantics.dispose();
      });
    }
    testWidgets('cannot be read: the error says of what', (tester) async {
      await open(tester, {'GET /courses/c1': (o) async => _down}, '/courses/c1/setup', name: '設定新課程', says: ['設定新課程']);
    });
  });

  for (final (where, size) in [
    ('phone', const Size(390, 844)),
    ('small phone', const Size(320, 480)),
    ('wide window', const Size(1280, 900)),
  ]) {
    testWidgets('signing in, $where: no band across the top, the language button in the corner', (tester) async {
      final semantics = tester.ensureSemantics();
      await bootApp(tester, FakeApi({}), location: '/login', size: size);
      expect(find.byType(UTopBar), findsNothing);
      final button = find.byType(LanguageMenuButton);
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getTopRight(button).dx, greaterThan(size.width - 16));
      expect(tester.getTopRight(button).dy, lessThan(16));
      expect(tester.getRect(button).overlaps(tester.getRect(find.byKey(const ValueKey('brand-logo')))), isFalse);
      final headings = find.semantics.byPredicate((n) => n.flagsCollection.isHeader).evaluate();
      expect(headings, hasLength(1));
      semantics.dispose();
    });
  }

  testWidgets('a page this version does not have: one sentence says what to do', (tester) async {
    await open(tester, {}, '/brand-new/page', name: '請更新 UniCou', says: ['目前的版本還不支援這個頁面，請重新整理。', '回首頁'], never: ['請更新 UniCou']);
    // No empty band either.
    expect(headHeight(tester), 1);
  });

  group('a person', () {
    testWidgets('name and username, once', (tester) async {
      await open(tester, {'GET /users/@lin.wei': (o) async => json(_profile)}, '/@lin.wei', name: '@lin.wei', says: ['林同學']);
      expect(find.text('@lin.wei'), findsOneWidget);
    });
    testWidgets('not found, or not read: says which username', (tester) async {
      await open(
        tester,
        {'GET /users/@nobody': (o) async => FakeResponse.error(404, 'common.errNotFound')},
        '/@nobody',
        name: '@nobody',
        says: ['找不到此使用者', '@nobody'],
      );
    });
    testWidgets('cannot be read: the error says of whom', (tester) async {
      await open(tester, {'GET /users/@lin.wei': (o) async => _down}, '/@lin.wei', name: '@lin.wei', says: ['@lin.wei']);
    });
  });

  testWidgets('a question with nothing in it says so instead of a blank page', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await signedInApi(
      activityRoutes(role: 'student'),
      me: meJson(id: 's1', role: 'student'),
    );
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false);
    await connectLive(
      tester,
      api,
      activities: [
        {...liveActivity(), 'items': <Object>[]},
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-no-items')), findsOneWidget);
    expectNamedNotShown(tester, '題目');
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  group('the pages that lost their title earlier say what could not be read', () {
    for (final (name, path, location) in [
      ('公告', 'GET /announcements/n1', '/courses/c1/announcements/n1'),
      ('公開討論', 'GET /discussions/d1', '/courses/c1/discussions/d1'),
    ]) {
      testWidgets(name, (tester) async {
        await open(tester, {path: (o) async => _down}, location, name: name, says: [], student: true);
        expect(tester.widget<Text>(find.byKey(const ValueKey('error-subject'))).data, name);
      });
    }
  });
}
