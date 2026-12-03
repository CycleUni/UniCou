import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

Completer<void>? _loading;

/// Loads Sign in with Apple JS once (sign_in_with_apple_web calls `AppleID.auth`, but does not load it). The CSP
/// allows it only in a build with APPLE_SERVICES_ID (tool/gen_headers.dart).
Future<void> loadAppleScript(String languageCode) {
  if (globalContext['AppleID'] != null) return Future.value();
  final pending = _loading;
  if (pending != null) return pending.future;
  final c = _loading = Completer<void>();
  final locale = languageCode == 'en' ? 'en_US' : 'zh_TW';
  final script = web.HTMLScriptElement()
    ..src = 'https://appleid.cdn-apple.com/appleauth/static/jsapi/appleid/1/$locale/appleid.auth.js'
    ..async = true;
  script.onload = ((web.Event _) => c.complete()).toJS;
  script.onerror = ((web.Event _) {
    _loading = null;
    c.completeError(StateError('Sign in with Apple JS failed to load'));
  }).toJS;
  web.document.head!.append(script);
  return c.future;
}

/// The Services ID's Return URL: the site origin with a trailing slash. The popup answers by postMessage, so
/// nothing is served there; Apple only checks that it is registered.
String appleWebRedirectUri() => '${web.window.location.origin}/';
