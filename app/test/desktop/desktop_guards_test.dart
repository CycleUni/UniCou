// What the macOS and Windows apps do differently (docs/02-SDD.md §22.83): each guard, on both.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/config/env.dart';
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
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../helpers/fake_api.dart';
import '../helpers/pump.dart';

final _desktop = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows});
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
bool get _onWindows => defaultTargetPlatform == TargetPlatform.windows;

const _shared = AppConfig(accountCenterUrl: 'https://cycleuni.com/account/', googleEnabled: true, appleEnabled: true);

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
          browserSignInProvider.overrideWithValue((session, {method}) {
            methods.add(method);
            return browser.future;
          }),
        ],
      );
      return api;
    }

    testWidgets('only buttons that open CycleUni in the browser: no password form, no Google of our own', (tester) async {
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

  testWidgets('the desktop apps have no Google sign-in of their own', (tester) async {
    expect(googleSignInAvailable('gid'), isFalse);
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
        builder: (context) => TextButton(
          onPressed: () => openDocument(context, '${Env.aboutBase}/terms?embed&theme=dark', 'Terms'),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(launched, ['${Env.aboutBase}/terms?theme=dark'], reason: 'a browser tab needs the site\'s own navigation');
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

  testWidgets('exam monitor: names the system, promises no screenshot detection, keeps only a Windows window out of captures', (
    tester,
  ) async {
    final os = _onWindows ? 'windows' : 'macos';
    expect(monitorDeviceType(), (client: 'other', os: os, browser: null));
    for (final locale in const [Locale('zh', 'TW'), Locale('en')]) {
      final l10n = await AppLocalizations.delegate.load(locale);
      expect(monitorDeviceLabel(l10n, client: 'other', os: os), _onWindows ? 'Windows App' : 'macOS App');
      final lines = examMonitorLines(l10n, fullscreen: true, cover: true, watermark: true);
      expect(lines, contains(l10n.examMonitorGateDesktop));
      expect(lines, containsAll([l10n.examMonitorGateCover, l10n.examMonitorGateWatermark, l10n.examMonitorGateItems]));
      for (final phone in [l10n.examMonitorGateAndroid, l10n.examMonitorGateIos, l10n.examMonitorGateFullscreen]) {
        expect(lines, isNot(contains(phone)));
      }
      final notes = examMonitorNotes(l10n);
      expect(notes, contains(l10n.examMonitorNotRecordedDesktop));
      expect(notes.contains(l10n.examMonitorCaptureWindows), _onWindows);
    }
    // Windows only: the window is left out of captures while a monitored paper is open.
    expect(ExamProtection().supported, _onWindows);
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
