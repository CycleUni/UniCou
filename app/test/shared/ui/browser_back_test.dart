import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

/// The browser's Back button: the platform reports another address; nothing pops.
void main() {
  Future<void> back(String to) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(MethodCall('pushRouteInformation', {'location': to, 'state': null})),
    (_) {},
  );

  Future<GoRouter> pump(WidgetTester tester, {required Widget home, required Widget next}) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: home),
        ),
        GoRoute(
          path: '/next',
          builder: (_, _) => Scaffold(body: next),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('a button that opened a page stops waiting when the browser goes back', (tester) async {
    await pump(
      tester,
      home: Builder(
        builder: (context) => UButton(onPressed: () => context.push('/next'), label: const Text('Open')),
      ),
      next: const Text('Next page'),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsOneWidget);
    await back('/');
    // A button that still waits spins, and this would never settle.
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsNothing);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsOneWidget);
  });

  testWidgets('the browser going back off a form with unsaved edits asks first', (tester) async {
    BrowserLeaveGuard.install();
    final text = TextEditingController();
    addTearDown(text.dispose);
    final router = await pump(
      tester,
      home: const Text('Home page'),
      next: UnsavedGuard(
        isDirty: () => text.text.isNotEmpty,
        listenable: text,
        child: UTextField(controller: text, label: 'Title'),
      ),
    );
    router.go('/next');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(UTextField), 'half a title');

    // Stay: the form is as it was.
    await back('/');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('half a title'), findsOneWidget);
    expect(find.text('Home page'), findsNothing);

    // Leave.
    await back('/');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('unsaved-discard')));
    await tester.pumpAndSettle();
    expect(find.text('Home page'), findsOneWidget);

    // Nothing typed: no question.
    text.clear();
    router.go('/next');
    await tester.pumpAndSettle();
    await back('/');
    await tester.pumpAndSettle();
    expect(find.text('Home page'), findsOneWidget);
  });
}
