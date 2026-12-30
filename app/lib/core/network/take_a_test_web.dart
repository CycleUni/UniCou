import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Whether the page has Take a Test's `SecureBrowser` API.
bool inTakeATest() => _object(globalContext, 'SecureBrowser') != null;

/// What `isEnvironmentSecure` answers, as it is; null without the API or when no answer comes within 2 seconds.
Future<Object?> askEnvironmentSecure() async {
  final security = _security('isEnvironmentSecure');
  if (security == null) return null;
  final done = Completer<Object?>();
  try {
    security.callMethod<JSAny?>(
      'isEnvironmentSecure'.toJS,
      (([JSAny? answer]) {
        if (!done.isCompleted) done.complete(answer.dartify());
      }).toJS,
    );
  } on Object {
    return null;
  }
  return done.future.timeout(const Duration(seconds: 2), onTimeout: () => null);
}

/// Calls `lockDown(true)` and waits for either callback, 5 seconds at most. Which one it was says nothing: where Windows
/// cannot lock (a restricted virtual PC, for one) success has been reported with the PC not locked.
Future<void> askLockDown() async {
  final security = _security('lockDown');
  if (security == null) return;
  final done = Completer<void>();
  final answered = (([JSAny? _]) {
    if (!done.isCompleted) done.complete();
  }).toJS;
  try {
    security.callMethod<JSAny?>('lockDown'.toJS, true.toJS, answered, answered);
  } on Object {
    return;
  }
  await done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
}

JSObject? _security(String method) {
  final box = _object(globalContext, 'SecureBrowser');
  final security = box == null ? null : _object(box, 'security');
  return security != null && security.has(method) ? security : null;
}

JSObject? _object(JSObject of, String name) {
  final value = of.getProperty<JSAny?>(name.toJS);
  return value == null || value.isUndefinedOrNull ? null : value as JSObject;
}
