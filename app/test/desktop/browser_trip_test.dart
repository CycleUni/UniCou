// The Windows sign-in's answer on a port of this computer (lib/shared/school_sso/browser_trip.dart), with real requests.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/shared/school_sso/browser_trip.dart';
import 'package:unicou_app/shared/school_sso/school_sso_native.dart';

Future<(int, String)> _get(int port, String path, {String method = 'GET', String? fetchMode, String? language}) async {
  final client = HttpClient();
  try {
    final request = await client.open(method, '127.0.0.1', port, path);
    if (fetchMode != null) request.headers.set('Sec-Fetch-Mode', fetchMode);
    if (language != null) request.headers.set('Accept-Language', language);
    final response = await request.close();
    return (response.statusCode, await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

class _Session extends Fake implements SessionService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every request with 400; these go to this computer only.
  setUp(() => HttpOverrides.global = null);

  test('the answer is the query of /sso; the page says to go back to the app', () async {
    final trip = await LoopbackTrip.listen();
    final (status, page) = await _get(trip.port, '/sso?code=abc');
    expect(status, 200);
    expect(page, allOf(contains('請返回 UniCou App'), isNot(contains('Return to'))));
    expect(await trip.answer, {'code': 'abc'});
    await expectLater(_get(trip.port, '/sso?code=again'), throwsA(isA<SocketException>()), reason: 'closed once answered');
  });

  test('the page is in the language of the browser', () async {
    final trip = await LoopbackTrip.listen();
    final (_, page) = await _get(trip.port, '/sso?code=abc', language: 'en-US,en;q=0.9,zh-TW;q=0.8');
    expect(page, allOf(contains('Return to the UniCou app'), isNot(contains('請回到'))));
    await trip.answer;
  });

  test('an error is an answer too; anything else asked of the port is not', () async {
    final trip = await LoopbackTrip.listen();
    expect((await _get(trip.port, '/favicon.ico')).$1, 404);
    expect((await _get(trip.port, '/sso')).$1, 404);
    expect((await _get(trip.port, '/other?code=x')).$1, 404);
    expect((await _get(trip.port, '/sso?code=x', method: 'POST')).$1, 404);
    expect((await _get(trip.port, '/sso?code=x', fetchMode: 'no-cors')).$1, 404, reason: "a web page's script or picture");
    await _get(trip.port, fetchMode: 'navigate', '/sso?sso_error=auth.errSchoolSsoFailed');
    expect(await trip.answer, {'sso_error': 'auth.errSchoolSsoFailed'});
  });

  group('browserTrip on Windows', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<Uri> launched;

    setUp(() {
      launched = [];
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    void browser(Future<bool> Function(Uri url) open) => messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return true;
      final url = Uri.parse((call.arguments as Map)['url'] as String);
      launched.add(url);
      return open(url);
    });

    Uri start(int? port) => Uri.parse('https://api.test/start').replace(queryParameters: {'port': '$port'});

    test('opens the system browser with the port and gets the answer from it', () async {
      browser((url) async {
        await _get(int.parse(url.queryParameters['port']!), '/sso?code=from-browser');
        return true;
      });
      expect(await browserTrip(start), {'code': 'from-browser'});
      expect(launched.single.host, 'api.test');
    });

    test('an answer that is not one of our error codes is never shown as it came', () async {
      for (final (sent, shown) in [
        ('auth.errSchoolSsoUnavailable', 'auth.errSchoolSsoUnavailable'),
        ('Call%20us%20now', 'auth.errSchoolSsoFailed'),
      ]) {
        browser((url) async {
          await _get(int.parse(url.queryParameters['port']!), '/sso?sso_error=$sent');
          return true;
        });
        await expectLater(signInAtAccountCenter(_Session()), throwsA(isA<AppError>().having((e) => e.code, 'code', shown)));
        expect(launched.last.path, endsWith('/auth/sso/account/start'));
        expect(launched.last.queryParameters['code_challenge'], hasLength(43));
      }
    });

    test('given up: null, and the port is closed', () async {
      browser((_) async => true);
      final trip = browserTrip(start);
      while (launched.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      cancelBrowserTrip();
      expect(await trip, isNull);
      await expectLater(_get(int.parse(launched.single.queryParameters['port']!), '/sso?code=late'), throwsA(isA<SocketException>()));
    });
  });
}
