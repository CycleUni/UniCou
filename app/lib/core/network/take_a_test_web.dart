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

/// Calls `lockDown(true)`. Both callbacks bring the state the PC is in now; no answer within 5 seconds counts as not locked.
Future<bool> askLockDown() async {
  final security = _security('lockDown');
  if (security == null) return false;
  final done = Completer<bool>();
  JSFunction answers({required bool unlessTold}) => (([JSAny? locked]) {
    if (done.isCompleted) return;
    final told = locked.dartify();
    done.complete(told is bool ? told : unlessTold);
  }).toJS;
  try {
    security.callMethod<JSAny?>('lockDown'.toJS, true.toJS, answers(unlessTold: true), answers(unlessTold: false));
  } on Object {
    return false;
  }
  return done.future.timeout(const Duration(seconds: 5), onTimeout: () => false);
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
