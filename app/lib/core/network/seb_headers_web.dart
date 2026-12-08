import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// What Safe Exam Browser's JavaScript API says about this page, as the headers the API checks (docs/05-seb-api.md §2).
/// SEB's newer web views (macOS, iOS) do not add its own hash headers to requests, so the app reads the two keys, which
/// SEB has already hashed with the page's address, and sends them with that address. Outside SEB there is no
/// `SafeExamBrowser` object and nothing is added.
Future<Map<String, String>> sebHeaders() async {
  final seb = await _safeExamBrowser();
  if (seb.isNotEmpty) return seb;
  return _takeATest();
}

/// Windows Take a Test has no key to send. Its page API says whether the environment is locked down, and the app
/// reports that in `X-UniCou-Tat`. The server treats it as the page's own word (docs/05-seb-api.md §8).
Future<Map<String, String>> _takeATest() async {
  final box = globalContext.getProperty<JSAny?>('SecureBrowser'.toJS);
  if (box == null || box.isUndefinedOrNull) return const {};
  final security = (box as JSObject).getProperty<JSAny?>('security'.toJS);
  if (security == null || security.isUndefinedOrNull) return const {};
  final sec = security as JSObject;
  if (!sec.has('isEnvironmentSecure')) return const {};
  final done = Completer<Object?>();
  sec.callMethod<JSAny?>(
    'isEnvironmentSecure'.toJS,
    ((JSAny? result) {
      if (!done.isCompleted) done.complete(result.dartify());
    }).toJS,
  );
  final raw = await done.future.timeout(const Duration(seconds: 2), onTimeout: () => null);
  Object? decoded = raw;
  if (raw is String) {
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      decoded = null;
    }
  }
  if (decoded is! Map) return const {};
  return {'X-UniCou-Tat': decoded['secure'] == true ? 'secure' : 'insecure'};
}

Future<Map<String, String>> _safeExamBrowser() async {
  final seb = globalContext.getProperty<JSAny?>('SafeExamBrowser'.toJS);
  if (seb == null || seb.isUndefinedOrNull) return const {};
  final security = (seb as JSObject).getProperty<JSAny?>('security'.toJS);
  if (security == null || security.isUndefinedOrNull) return const {};
  final sec = security as JSObject;
  // The keys are computed for the address the page has now; SEB for macOS and iOS recomputes them on request.
  if (sec.has('updateKeys')) {
    final done = Completer<void>();
    sec.callMethod<JSAny?>(
      'updateKeys'.toJS,
      (() {
        if (!done.isCompleted) done.complete();
      }).toJS,
    );
    await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
  }
  String? text(String name) {
    final v = sec.getProperty<JSAny?>(name.toJS);
    return v.isA<JSString>() ? (v! as JSString).toDart : null;
  }

  final config = text('configKey');
  final browser = text('browserExamKey');
  if (config == null && browser == null) return const {};
  return {
    'X-UniCou-Seb-Page': web.window.location.href,
    'X-UniCou-Seb-Config-Key': ?config,
    'X-UniCou-Seb-Browser-Key': ?browser,
  };
}
