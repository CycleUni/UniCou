import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/analytics/analytics.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/core/update/app_updates.dart';
import 'package:unicou_app/core/update/play_updates.dart';
import 'package:unicou_app/features/auth/account_page.dart';
import 'package:unicou_app/features/courses/join_course_page.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> _student(String id) => {...meJson(id: id, role: 'student'), 'default_student_no': 'no-of-$id'};

class _Play implements PlayUpdates {
  @override
  void Function()? onDownloaded;
  @override
  Future<PlayUpdateInfo?> check() async => null;
  @override
  Future<bool> startFlexible() async => true;
  @override
  Future<bool> startImmediate() async => true;
  @override
  Future<bool> complete() async => true;
}

class _Views implements Analytics {
  final views = <String>[];
  @override
  void pageView(String path) => views.add(path);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late Completer<FakeResponse> answer;
  late FakeApi api;

  /// The App opened on u1's saved account at [location]; [answer] is what the server then says.
  Future<ProviderContainer> open(WidgetTester tester, String location, {List<Override> extra = const []}) async {
    answer = Completer();
    await PageCache(const LocalStore(), DateTime.now).write('u1', CacheEntry.account, _student('u1'));
    api = FakeApi({
      ...courseRoutes(),
      'GET /me': (o) => answer.future,
      'GET /me/home': (o) async => json(homeJson()),
      'POST /courses/join': (o) async => json({'course_id': 'c1'}),
    }, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
    final c = await bootApp(tester, api, location: location, settle: false, extra: extra);
    expect((c.read(authStateProvider) as SignedIn).userId, 'u1');
    return c;
  }

  Future<void> says(WidgetTester tester, String id) async {
    answer.complete(json(_student(id)));
    await pumpFrames(tester, 20);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<EditableText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText))).controller.text;

  testWidgets("somebody else answers on the join page: Home, and nothing of u1's form is left to send", (tester) async {
    final c = await open(tester, '/courses/join?code=ABC234');
    expect(text(tester, 'join-student-no'), 'no-of-u1');
    await says(tester, 'u2');
    expect((c.read(authStateProvider) as SignedIn).userId, 'u2');
    expect(find.byType(JoinCoursePage, skipOffstage: false), findsNothing);
    expect(currentPath(c), '/home');
    expect(find.byType(HomePage), findsOneWidget);
    c.read(routerProvider).go('/courses/join?code=ABC234');
    await pumpFrames(tester);
    expect(text(tester, 'join-student-no'), 'no-of-u2');
    expect(api.calls('POST', '/courses/join'), isEmpty);
    await close(tester);
  });

  testWidgets('a dialog and a pushed page open at the switch are gone', (tester) async {
    final c = await open(tester, '/home');
    unawaited(c.read(routerProvider).push('/me'));
    await pumpFrames(tester);
    expect(find.byType(AccountPage), findsOneWidget);
    unawaited(
      showUDialog<void>(
        context: c.read(routerProvider).routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const Center(child: Text('typed by u1')),
      ),
    );
    await pumpFrames(tester);
    expect(find.text('typed by u1'), findsOneWidget);
    await says(tester, 'u2');
    expect(find.text('typed by u1', skipOffstage: false), findsNothing);
    expect(find.byType(AccountPage, skipOffstage: false), findsNothing);
    expect(topPath(c), '/home');
    await close(tester);
  });

  testWidgets('a tab kept behind the one in front starts over', (tester) async {
    final c = await open(tester, '/courses/join');
    await tester.enterText(find.byKey(const ValueKey('join-student-no')), 'typed by u1');
    await tester.tap(find.text('課表'));
    await pumpFrames(tester);
    expect(currentPath(c), '/timetable');
    expect(find.text('typed by u1', skipOffstage: false), findsOneWidget);
    await says(tester, 'u2');
    expect(find.text('typed by u1', skipOffstage: false), findsNothing);
    expect(currentPath(c), '/home');
    await tester.tap(find.text('課程'));
    await pumpFrames(tester);
    expect(currentPath(c), '/courses');
    await close(tester);
  });

  testWidgets('the same account confirmed: the page stays as it is', (tester) async {
    final c = await open(tester, '/courses/join');
    final router = c.read(routerProvider);
    await tester.enterText(find.byKey(const ValueKey('join-student-no')), 'typed by u1');
    await says(tester, 'u1');
    expect(text(tester, 'join-student-no'), 'typed by u1');
    expect(c.read(routerProvider), same(router));
    await close(tester);
  });

  testWidgets('what follows the router goes on: page views, and an update ready to install', (tester) async {
    final play = _Play();
    final analytics = _Views();
    final c = await open(
      tester,
      '/timetable',
      extra: [playUpdatesProvider.overrideWithValue(play), analyticsProvider.overrideWithValue(analytics)],
    );
    play.onDownloaded!();
    await says(tester, 'u2');
    expect(c.read(appUpdatesProvider).ready, isTrue);
    expect(analytics.views.last, '/home');
    c.read(routerProvider).go('/courses');
    await pumpFrames(tester);
    expect(analytics.views.last, '/courses');
    await close(tester);
  });
}
