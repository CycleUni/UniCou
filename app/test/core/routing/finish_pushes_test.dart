import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/finish_pushes.dart';

/// The browser's Back hands the App the history entry of the page before: the state the App reported with it.
void main() {
  final entries = <Object?>[];
  late GoRouter router;
  final log = <String>[];

  Future<void> start(WidgetTester tester) async {
    entries.clear();
    log.clear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, (call) async {
      if (call.method == 'routeInformationUpdated') entries.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, null));
    GoRoute page(String name) => GoRoute(path: '/$name', builder: (_, _) => Text(name));
    router = GoRouter(initialLocation: '/list', routes: [page('list'), page('row'), page('edit'), page('other')]);
    addTearDown(router.dispose);
    finishPushesClosedByBrowser(router);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  Future<void> push(WidgetTester tester, String to) async {
    unawaited(router.push<Object?>(to).then((v) => log.add('$to closed: $v')));
    await tester.pumpAndSettle();
  }

  Future<void> browserBack(WidgetTester tester, int entry) async {
    final e = entries[entry]! as Map<Object?, Object?>;
    await router.routeInformationProvider.didPushRouteInformation(RouteInformation(uri: Uri.parse(e['uri']! as String), state: e['state']));
    await tester.pumpAndSettle();
  }

  testWidgets('the browser\'s Back lets the page below go on, one page at a time', (tester) async {
    await start(tester);
    final list = entries.length - 1;
    await push(tester, '/row');
    final row = entries.length - 1;
    await push(tester, '/edit');
    await browserBack(tester, row);
    expect(find.text('row'), findsOneWidget);
    expect(log, ['/edit closed: null']);
    await browserBack(tester, list);
    expect(find.text('list'), findsOneWidget);
    expect(log, ['/edit closed: null', '/row closed: null']);
  });

  testWidgets('a page kept open by the browser\'s Back still answers the one who opened it', (tester) async {
    await start(tester);
    await push(tester, '/row');
    final row = entries.length - 1;
    await push(tester, '/edit');
    await browserBack(tester, row);
    router.pop('saved');
    await tester.pumpAndSettle();
    expect(log, ['/edit closed: null', '/row closed: saved']);
  });

  testWidgets('the App\'s own back answers once; leaving for another page answers nobody', (tester) async {
    await start(tester);
    await push(tester, '/row');
    router.pop('x');
    await tester.pumpAndSettle();
    expect(log, ['/row closed: x']);
    await push(tester, '/row');
    router.go('/other');
    await tester.pumpAndSettle();
    expect(log, ['/row closed: x']);
  });
}
