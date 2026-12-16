import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Whether this page runs inside Safe Exam Browser: its JavaScript API (`SafeExamBrowser`, macOS and iOS, and newer
/// Windows versions) or the `SEB/<version>` SEB adds to the user agent on every platform. A page can fake either;
/// this only decides what the App shows, never what the server allows.
bool inSafeExamBrowser() {
  final api = globalContext.getProperty<JSAny?>('SafeExamBrowser'.toJS);
  if (api != null && !api.isUndefinedOrNull) return true;
  return RegExp(r'\bSEB/\d').hasMatch(web.window.navigator.userAgent);
}

/// Whether this page runs inside Windows Take a Test (its `SecureBrowser` API). Like [inSafeExamBrowser], only decides
/// what the App shows (a signed-out student gets the short code screen there); the server never trusts it.
bool inTakeATest() {
  final api = globalContext.getProperty<JSAny?>('SecureBrowser'.toJS);
  return api != null && !api.isUndefinedOrNull;
}

const _key = 'unicou.seb_lock';

/// The exam this SEB session was opened for, kept in the tab's session storage so a reload on another allowed page
/// (an open-book announcement, the sign-in page) stays locked to it. SEB starts every session with empty storage.
String? readSebLock() {
  try {
    return web.window.sessionStorage.getItem(_key);
  } on Object {
    return null;
  }
}

void writeSebLock(String value) {
  try {
    web.window.sessionStorage.setItem(_key, value);
  } on Object {
    // Storage refused: the lock still holds until the page reloads.
  }
}

/// Loads [path] as a page: SEB quits when it is the quit URL of its settings; otherwise the App shows how to quit.
void leaveSafeExamBrowser(String path) => web.window.location.assign(Uri.base.resolve(path).toString());
