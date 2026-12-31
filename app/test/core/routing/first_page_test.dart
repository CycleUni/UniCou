import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/routing/first_page.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/auth/account_page.dart';
import 'package:unicou_app/features/auth/login_page.dart';
import 'package:unicou_app/features/auth/splash_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<ProviderContainer> boot(WidgetTester tester) async {
  final api = FakeApi({
    'GET /me': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
    'GET /me/home': (o) async => json(homeJson()),
    'GET /courses': (o) async => json({'results': <Object>[]}),
  });
  await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  await tester.pumpWidget(ProviderScope(overrides: api.overrides(), child: const UniCouApp()));
  return ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
}

void main() {
  testWidgets('the first page appears in place; the next one slides in', (tester) async {
    final c = await boot(tester);
    expect(find.byType(SplashPage), findsOneWidget);
    c.read(authStateProvider.notifier).set(const SignedOut());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getTopLeft(find.byType(LoginPage)).dx, 0);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(LoginPage)).dx, 0);

    c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u', role: GlobalRole.student, displayName: 'S'));
    await tester.pumpAndSettle();
    unawaited(c.read(routerProvider).push('/me'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getTopLeft(find.byType(AccountPage)).dx, greaterThan(0));
    await tester.pumpAndSettle();
  });

  testWidgets('phones: held while a saved account is read, for at most 300 ms', (tester) async {
    final binding = WidgetsBinding.instance;
    await tester.pumpWidget(const SizedBox());
    binding.resetFirstFrameSent();
    final api = FakeApi({'GET /me': (o) => Completer<FakeResponse>().future});
    await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
    await tester.pumpWidget(ProviderScope(overrides: api.overrides(), child: const UniCouApp()));
    expect(find.byType(SplashPage), findsOneWidget);
    expect(binding.sendFramesToEngine, isFalse);
    await tester.pump(const Duration(milliseconds: 299));
    expect(binding.sendFramesToEngine, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(binding.sendFramesToEngine, isTrue);
  });

  testWidgets('the launch screen is held until it is released, at the latest after five seconds', (tester) async {
    final binding = WidgetsBinding.instance;
    await tester.pumpWidget(const SizedBox());
    binding.resetFirstFrameSent();
    FirstPage.holdLaunchScreen();
    FirstPage.holdLaunchScreen();
    expect(binding.sendFramesToEngine, isFalse);
    FirstPage.releaseLaunchScreen();
    FirstPage.releaseLaunchScreen();
    expect(binding.sendFramesToEngine, isTrue);
    binding.resetFirstFrameSent();
    FirstPage.holdLaunchScreen();
    await tester.pump(const Duration(seconds: 5));
    expect(binding.sendFramesToEngine, isTrue);
  });
}
