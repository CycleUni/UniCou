import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors/app_error.dart';
import '../../core/platform/capabilities.dart';

/// The app's redirect scheme; the API sends `com.cycleuni.unicou:/sso?code=…` (or `?sso_error=…`) back.
const _callbackScheme = 'com.cycleuni.unicou';

/// One trip to a sign-in page in the system's browser, never a web view. [start] builds the page's address; its `port`
/// is null where the answer comes back on the app's URI scheme. Returns the answer's query, or null when the person
/// closed or cancelled it.
Future<Map<String, String>?> browserTrip(Uri Function(int? port) start) async {
  if (PlatformCapabilities.current().loopbackSignIn) {
    cancelBrowserTrip();
    final trip = _loopback = await LoopbackTrip.listen();
    try {
      if (!await launchUrl(start(trip.port), mode: LaunchMode.externalApplication)) {
        throw const AppError(code: 'auth.errSchoolSsoFailed');
      }
      return await trip.answer;
    } finally {
      trip.cancel();
      if (_loopback == trip) _loopback = null;
    }
  }
  // iOS, Android and macOS: ASWebAuthenticationSession / Custom Tabs.
  try {
    final result = await FlutterWebAuth2.authenticate(url: start(null).toString(), callbackUrlScheme: _callbackScheme);
    return Uri.parse(result).queryParameters;
  } on PlatformException catch (e) {
    if (e.code == 'CANCELED') return null;
    throw const AppError(code: 'auth.errSchoolSsoFailed');
  }
}

LoopbackTrip? _loopback;

/// Gives up the running trip where the system cannot tell that its browser page was closed (Windows).
void cancelBrowserTrip() => _loopback?.cancel();

/// Windows: the sign-in's answer arrives as one request to `http://127.0.0.1:<port>/sso` (RFC 8252 §7.3), on a port the
/// system picks, open only while a sign-in runs and only to this computer. What arrives is worth nothing by itself: the
/// code is redeemed with this run's PKCE verifier, so an answer someone else planted is refused by the API.
class LoopbackTrip {
  LoopbackTrip._(this._server) : port = _server.port {
    _server.listen(_handle, onError: (Object _) {});
    _timeout = Timer(lifetime, cancel);
  }

  static Future<LoopbackTrip> listen() async => LoopbackTrip._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  /// The API forgets a started sign-in after ten minutes.
  static const lifetime = Duration(minutes: 10);

  final HttpServer _server;
  final _answer = Completer<Map<String, String>?>();
  late final Timer _timeout;

  final int port;

  /// The answer's query; null when cancelled or never answered.
  Future<Map<String, String>?> get answer => _answer.future;

  void cancel() => _finish(null);

  void _finish(Map<String, String>? query) {
    if (_answer.isCompleted) return;
    _timeout.cancel();
    _answer.complete(query);
    // Not forced: the browser still gets its page.
    unawaited(_server.close());
  }

  Future<void> _handle(HttpRequest request) async {
    final query = request.uri.queryParameters;
    // Browsers say how a request came about: a web page's script or picture asking the port is not the answer.
    final navigation = (request.headers.value('sec-fetch-mode') ?? 'navigate') == 'navigate';
    final ours =
        navigation &&
        request.method == 'GET' &&
        request.uri.path == '/sso' &&
        (query.containsKey('code') || query.containsKey('sso_error'));
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..contentType = ContentType.html;
    response.persistentConnection = false;
    response.statusCode = ours ? HttpStatus.ok : HttpStatus.notFound;
    if (ours) response.add(utf8.encode(_page(chinese: (request.headers.value('accept-language') ?? 'zh').toLowerCase().startsWith('zh'))));
    try {
      await response.close();
    } on Object {
      // The browser went away; the answer still counts.
    }
    if (ours) _finish(query);
  }

  /// In the browser's own language: this page is outside the app and does not know the app's.
  static String _page({required bool chinese}) =>
      '<!doctype html><html lang="${chinese ? 'zh-Hant-TW' : 'en'}"><head><meta charset="utf-8"><title>UniCou</title>'
      '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark"></head>'
      '<body style="font-family:system-ui,sans-serif;text-align:center;padding:20vh 24px 0">'
      '<p style="font-size:20px">${chinese ? '請回到 UniCou App，這個頁面可以關閉了。' : 'Return to the UniCou app. You can close this page.'}</p>'
      '</body></html>';
}
