import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Whether this page runs inside Safe Exam Browser (its user agent says `SEB/…`, or its JavaScript API is there) or
/// Windows Take a Test (its `SecureBrowser` API). Only decides which screen a signed-out student sees: the server
/// never trusts it.
bool inExamBrowser() {
  bool has(String name) {
    final v = globalContext.getProperty<JSAny?>(name.toJS);
    return v != null && !v.isUndefinedOrNull;
  }

  return web.window.navigator.userAgent.contains('SEB/') || has('SafeExamBrowser') || has('SecureBrowser');
}
