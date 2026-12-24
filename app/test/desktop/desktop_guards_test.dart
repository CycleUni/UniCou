// What the macOS and Windows apps do differently (docs/02-SDD.md §22.83): each guard, on both.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/features/attendance/scan_camera.dart';
import 'package:unicou_app/features/exam/exam_native_protection.dart';
import 'package:unicou_app/features/exam/monitor_device.dart';
import 'package:unicou_app/features/friends/friend_scanner.dart';
import 'package:unicou_app/features/seb/exam_protection.dart';
import 'package:unicou_app/features/timetable/calendar_feed.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/google/google_sign_in_button.dart';
import 'package:unicou_app/shared/legal/open_document_native.dart';
import 'package:unicou_app/shared/school_sso/school_sso.dart';
import 'package:unicou_app/shared/turnstile/turnstile.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../helpers/fake_api.dart';
import '../helpers/pump.dart';

final _desktop = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows});
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
bool get _onWindows => defaultTargetPlatform == TargetPlatform.windows;

const _shared = AppConfig(
  turnstileSiteKey: 'k',
  webAuthMode: 'cookie',
  accountCenterUrl: 'https://cycleuni.com/account/',
  googleClientId: 'gid',
  appleEnabled: true,
);

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  group('sign-in with shared accounts', () {
    late List<String?> methods;
    late Completer<bool> browser;

    Future<FakeApi> open(WidgetTester tester) async {
      methods = [];
      // Made inside the test, for its fake clock.
      browser = Completer();
      final api = FakeApi({
        'GET /courses': (o) async => json({'results': <Object>[]}),
      });
      await bootApp(
        tester,
        api,
        location: '/login',
        config: _shared,
        extra: [
          desktopSignInProvider.overrideWithValue((session, {method}) {
            methods.add(method);
            return browser.future;
          }),
        ],
      );
      return api;
    }

    testWidgets('only buttons that open CycleUni in the browser: no password form, no bot check, no Google of our own', (tester) async {
      final api = await open(tester);
      expect(_key('login-email'), findsNothing);
      expect(_key('fake-google'), findsNothing);
      for (final (button, method) in [('apple-button', 'apple'), ('google-button', 'google'), ('account-center-button', null)]) {
        browser = Completer()..complete(true);
        await tester.tap(_key(button));
        await tester.pumpAndSettle();
        expect(methods.last, method);
      }
      expect(api.calls('POST', '/auth/google'), isEmpty);
    }, variant: _desktop);

    testWidgets('while the browser has it the page says so; only Windows needs a way to give up', (tester) async {
      await open(tester);
      await tester.tap(_key('account-center-button'));
      await tester.pump();
      expect(_key('sign-in-in-browser'), findsOneWidget);
      expect(_key('sign-in-give-up'), _onWindows ? findsOneWidget : findsNothing);
      browser.complete(false);
      await tester.pumpAndSettle();
      expect(_key('sign-in-cancelled'), findsOneWidget);
      expect(_key('sign-in-in-browser'), findsNothing);
      expect(tester.widget<UButton>(_key('account-center-button')).onPressed, isNotNull);
    }, variant: _desktop);

    testWidgets('a failure is shown and the page can be used again', (tester) async {
      await open(tester);
      await tester.tap(_key('google-button'));
      await tester.pump();
      browser.completeError(const AppError(code: 'auth.errSchoolSsoFailed'));
      await tester.pumpAndSettle();
      expect(_key('error-banner'), findsOneWidget);
      expect(tester.widget<UButton>(_key('google-button')).onPressed, isNotNull);
    }, variant: _desktop);
  });

  testWidgets('desktopSignInProvider: the desktop apps only', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(desktopSignInProvider), isNotNull);
    expect(googleSignInAvailable('gid'), isFalse);
  }, variant: _desktop);

  testWidgets('phones keep their own sign-in', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(desktopSignInProvider), isNull);
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('the bot check needs a web view: Windows says it is unavailable, macOS runs it', (tester) async {
    expect(TurnstileField.usable('0x4AAA'), !_onWindows);
    await bootApp(tester, FakeApi({}), location: '/login');
    expect(find.byType(TurnstileField), findsOneWidget);
    expect(
      find.text(AppLocalizations.of(tester.element(find.byType(TurnstileField))).turnstileUnavailable),
      _onWindows ? findsOneWidget : findsNothing,
    );
  }, variant: _desktop);

  testWidgets('a document opens in the browser where the app has no web view', (tester) async {
    final launched = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
      if (call.method == 'launch') launched.add((call.arguments as Map)['url'] as String);
      return true;
    });
    await pumpApp(
      tester,
      Builder(
        builder: (context) =>
            TextButton(onPressed: () => openDocument(context, 'https://help.example/terms', 'Terms'), child: const Text('open')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(launched, ['https://help.example/terms']);
    expect(find.text('open'), findsOneWidget, reason: 'no page was pushed');
  }, variant: _windows);

  testWidgets('cameras: a Mac scans from the button only, Windows types the code; no photo or friend scanner', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final camera = c.read(attendanceCameraProvider);
    expect(camera.available, !_onWindows);
    expect(camera.autoStart, isFalse);
    expect(cameraAvailable, isFalse);
    expect(c.read(scanAvailableProvider), isFalse);
  }, variant: _desktop);

  testWidgets('exam monitor: names the system, promises no screenshot detection, starts no phone protection', (tester) async {
    final os = _onWindows ? 'windows' : 'macos';
    expect(monitorDeviceType(), (client: 'other', os: os, browser: null));
    for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
      final l10n = await AppLocalizations.delegate.load(locale);
      expect(monitorDeviceLabel(l10n, client: 'other', os: os), _onWindows ? 'Windows App' : 'macOS App');
      final lines = examMonitorLines(l10n, fullscreen: true);
      expect(lines, contains(l10n.examMonitorGateDesktop));
      expect(lines, isNot(contains(l10n.examMonitorGateApp)));
      expect(lines, isNot(contains(l10n.examMonitorGateFullscreen)));
    }
    expect(ExamProtection().supported, isFalse);
  }, variant: _desktop);

  testWidgets('calendar feed: Windows has no webcal handler, so Google Calendar first', (tester) async {
    final launched = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
      if (call.method == 'launch') launched.add((call.arguments as Map)['url'] as String);
      return true;
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await c.read(openCalendarSubscriptionProvider)(Uri.parse('webcal://unicou.app/cal/a.ics'));
    expect(launched.single, startsWith(_onWindows ? 'https://calendar.google.com/' : 'webcal://'));
  }, variant: _desktop);
}
