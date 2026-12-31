import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../../core/platform/capabilities.dart';
import 'passkeys.dart';

PasskeyDevice passkeyDevice(PlatformCapabilities platform) => const WebPasskeyDevice();

/// The browser's WebAuthn, with its own JSON helpers (`parse…OptionsFromJSON`, `toJSON`); a browser without them has no
/// passkeys here.
class WebPasskeyDevice extends PasskeyDevice {
  const WebPasskeyDevice();

  JSObject? get _credential => globalContext['PublicKeyCredential'] as JSObject?;

  @override
  Future<bool> available({required bool shared}) async {
    final pkc = _credential;
    if (pkc == null || !pkc.has('parseCreationOptionsFromJSON') || !pkc.has('parseRequestOptionsFromJSON')) return false;
    if (!shared) return true;
    if (!pkc.has('getClientCapabilities')) return false;
    try {
      final capabilities = await pkc.callMethod<JSPromise<JSObject>>('getClientCapabilities'.toJS).toDart;
      return (capabilities['relatedOrigins'] as JSBoolean?)?.toDart ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>?> create(Map<String, dynamic> options) => _ask('create', 'parseCreationOptionsFromJSON', options);

  @override
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options) => _ask('get', 'parseRequestOptionsFromJSON', options);

  Future<Map<String, dynamic>?> _ask(String method, String parse, Map<String, dynamic> options) async {
    try {
      final request = JSObject();
      request['publicKey'] = _credential!.callMethod<JSObject>(parse.toJS, options.jsify());
      final container = web.window.navigator.credentials as JSObject;
      final made = await container.callMethod<JSPromise<JSObject?>>(method.toJS, request).toDart;
      if (made == null) return passkeyFailure('cancelled');
      final json = (globalContext['JSON']! as JSObject).callMethod<JSString>('stringify'.toJS, made.callMethod<JSObject>('toJSON'.toJS));
      return jsonDecode(json.toDart) as Map<String, dynamic>;
    } on Object catch (e) {
      return passkeyFailure(switch (_name(e)) {
        // Closed, or the browser's own time ran out.
        'NotAllowedError' || 'AbortError' => 'cancelled',
        'InvalidStateError' => 'exists',
        _ => 'unavailable',
      });
    }
  }

  /// A DOMException's name.
  String _name(Object error) {
    try {
      return ((error as JSObject)['name']! as JSString).toDart;
    } on Object {
      return '';
    }
  }
}
