import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/realtime/live_connection.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/demo/demo_app.dart';
import 'package:unicou_app/demo/demo_backend.dart';
import 'package:unicou_app/shared/forms/error_banner.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';
import 'package:unicou_app/shared/widgets/skeleton.dart';

import '../layout/layout_matrix.dart' show loadLayoutFonts;

/// Fails on anything that opens a real connection (dart:io's WebSocket goes through HttpClient too).
class NoNetwork extends HttpOverrides {
  final opened = <String>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    opened.add('HttpClient');
    throw StateError('the demo opened a real connection');
  }
}

final ideograph = RegExp('[\u4e00-\u9fff]');

/// Chinese the App itself shows in English.
const appOwn = ['中文'];

/// Every page of the demo (test/demo/pages.json, shared with tool/check_demo.mjs).
List<String> pagesFor({required bool student}) {
  final all = jsonDecode(File('test/demo/pages.json').readAsStringSync()) as Map<String, dynamic>;
  return [...all['both'] as List, ...all[student ? 'student' : 'teacher'] as List].cast<String>();
}

/// A closed sheet has no code screen, and the demo's course has no slides.
const notInDemo = {'/courses/:cid/attendance/:atid/code', '/courses/:cid/live/slides/:sid'};

/// The first lines of cards that a button beside them pushed down: they start where a card's text does (16, at most 20 px).
Iterable<String> _lowTitles() sync* {
  double top(Element e) => (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
  double height(Element e) => (e.renderObject! as RenderBox).size.height;
  for (final card in find.byWidgetPredicate((w) => w is UCard || w is UObjectCard).hitTestable().evaluate()) {
    // One line and its button: centred on each other.
    if (height(card) < 88) continue;
    Finder inside(bool Function(Widget) test) =>
        find.descendant(of: find.byElementPredicate((e) => e == card), matching: find.byWidgetPredicate(test));
    final icon = RegExp('^[\ue000-\uf8ff]\$');
    final lines = inside((w) => w is RichText && !icon.hasMatch(w.text.toPlainText())).evaluate().toList()
      ..sort((a, b) => top(a).compareTo(top(b)));
    if (lines.isEmpty) continue;
    // A table of fields has no title to push.
    final first = find.byElementPredicate((e) => e == lines.first);
    if (find.ancestor(of: first, matching: find.byType(UTextField)).evaluate().isNotEmpty) continue;
    final offset = top(lines.first) - top(card);
    final beside = inside((w) => w is UButton || w is UIconButton || w is UMenuButton)
        .evaluate()
        .any((b) => top(b) - top(card) < offset && top(b) + height(b) > top(lines.first));
    if (offset > 20 && beside) yield (lines.first.widget as RichText).text.toPlainText();
  }
}

void main() {
  setUpAll(loadLayoutFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(ProviderContainer, DemoBackend)> boot(WidgetTester tester, Map<String, String> query, {List<Override> extra = const []}) async {
    final backend = demoBackendFor(query);
    late Widget app;
    await tester.runAsync(() async => app = await demoApp(backend, query: query, extra: extra));
    await tester.pumpWidget(app);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return (ProviderScope.containerOf(tester.element(find.byType(UniCouApp))), backend);
  }

  for (final (name, query) in [
    ('teacher, zh', {'lang': 'zh'}),
    ('teacher, en', {'lang': 'en'}),
    ('student, zh', {'lang': 'zh', 'as': 'student'}),
    ('student, en', {'lang': 'en', 'as': 'student'}),
  ]) {
    testWidgets('every page opens without an error or an endless wait, and nothing connects: $name', (tester) async {
      tester.view
        ..physicalSize = const Size(1280, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final net = NoNetwork();
      final before = HttpOverrides.current;
      HttpOverrides.global = net;
      addTearDown(() => HttpOverrides.global = before);

      final (c, b) = await boot(tester, query);
      final problems = <String>[];
      for (final page in pagesFor(student: query['as'] == 'student')) {
        // By way of Home: `go` between two pages of one route keeps the first one's state.
        c.read(routerProvider).go('/home');
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        c.read(routerProvider).go(page);
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        for (Object? e = tester.takeException(); e != null; e = tester.takeException()) {
          problems.add('$page: threw ${'$e'.split('\n').take(3).join(' ')}');
        }
        bool shown(Type t) => find.byType(t).hitTestable().evaluate().isNotEmpty;
        if (shown(ErrorView) || shown(ErrorBanner)) problems.add('$page: error state');
        if (shown(SkeletonList) || shown(USpinner)) problems.add('$page: still loading');
        if (find.byKey(const ValueKey('update-needed')).evaluate().isNotEmpty) problems.add('$page: unknown page');
        if (b.unhandled.isNotEmpty) {
          problems.add('$page: unhandled ${b.unhandled}');
          b.unhandled.clear();
        }
        if (c.read(routerProvider).routerDelegate.currentConfiguration.uri.path == '/login') problems.add('$page: the sign-in page');
        // One page, one bar: a page inside the course frame with a bar of its own shows two ways back.
        for (final size in const [Size(390, 844), Size(1280, 1000)]) {
          tester.view.physicalSize = size;
          await tester.pump(const Duration(milliseconds: 100));
          final backs = find.byType(UBackButton).hitTestable().evaluate().length;
          final bars = find
              .byWidgetPredicate((w) => w is UTopBar && w.title != null)
              .evaluate()
              .where((e) => find.byElementPredicate((x) => x == e).hitTestable().evaluate().isNotEmpty)
              .length;
          for (final low in _lowTitles()) {
            problems.add('$page at ${size.width}: a button pushes "$low" down in its card');
          }
          if (backs > 1 || bars > 1) problems.add('$page at ${size.width}: $backs back buttons, $bars titled bars');
        }
        if (query['lang'] == 'en') {
          for (final t in find.byType(RichText).hitTestable().evaluate()) {
            final text = (t.widget as RichText).text.toPlainText();
            if (ideograph.hasMatch(text) && !appOwn.any(text.contains)) problems.add('$page: Chinese "$text"');
          }
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
      expect(net.opened, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
    });
  }

  test('the list has every page of the App but the ones outside the demo', () {
    final source = File('test/core/routing/route_paths_test.dart').readAsStringSync();
    final expected = RegExp("'(/[^']*)'").allMatches(source.substring(source.indexOf('expectedPaths'))).map((m) => m[1]!).toSet();
    final pages = {...pagesFor(student: false), ...pagesFor(student: true)}.map((p) => p.split('?').first);
    bool listed(String route) => pages.any(RegExp('^${route.replaceAll(RegExp(r':\w+'), '[^/]+')}\$').hasMatch);
    expect({
      for (final r in expected)
        if (!listed(r)) r,
    }, notInDemo);
  });

  testWidgets('signing out is named for what it does in the demo: load it again', (tester) async {
    var reloads = 0;
    final (c, _) = await boot(tester, const {}, extra: [reloadDemoProvider.overrideWithValue(() => reloads++)]);
    c.read(routerProvider).go('/me');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('logout')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('清除示範資料並重新開始'), findsOneWidget);
    expect(find.text('登出'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('logout')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(reloads, 1);
    expect(c.read(authStateProvider), isA<SignedIn>());
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('the demo keeps no pages on the device', (tester) async {
    final (c, _) = await boot(tester, const {});
    expect(c.read(authStateProvider), isA<SignedIn>());
    expect(c.read(pageCacheProvider).enabled, isFalse);
    expect((await SharedPreferences.getInstance()).getKeys().where((k) => k.contains('page_cache')), isEmpty);
  });

  test('the live channel is the in-memory one', () {
    expect(DemoBackend().connect(Uri.parse('wss://demo.invalid/api/v1/me/live/ws'), const []), isNot(isA<WebSocketLiveConnection>()));
  });
}
