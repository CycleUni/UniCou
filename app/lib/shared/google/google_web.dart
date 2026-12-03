import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../l10n/gen/app_localizations.dart';
import '../auth/id_credential.dart';

const _scriptUrl = 'https://accounts.google.com/gsi/client';

Completer<void>? _loading;

Future<void> _ensureScript() {
  if (_gsi() != null) return Future.value();
  final pending = _loading;
  if (pending != null) return pending.future;
  final c = _loading = Completer<void>();
  final script = web.HTMLScriptElement()
    ..src = _scriptUrl
    ..async = true;
  script.onload = ((web.Event _) => c.complete()).toJS;
  script.onerror = ((web.Event _) {
    _loading = null;
    c.completeError(StateError('Google Identity Services failed to load'));
  }).toJS;
  web.document.head!.append(script);
  return c.future;
}

/// `google.accounts.id`, once the script has run.
JSObject? _gsi() {
  final google = globalContext['google'];
  if (google == null) return null;
  final accounts = (google as JSObject)['accounts'];
  if (accounts == null) return null;
  return (accounts as JSObject)['id'] as JSObject?;
}

/// GIS has one callback per page; the most recently built button owns it.
ValueChanged<IdCredential>? _onCredential;
String? _initializedFor;

/// GIS takes the nonce at initialize, so it is one per page load; its raw value stays in memory.
final _nonce = OidcNonce.generate();

/// The web has no programmatic Google sign-in: Google Identity Services only starts from its own button.
Future<IdCredential?> platformGoogleCredential(String clientId) =>
    Future.error(UnsupportedError('Google sign-in on the web starts from the Google button'));

Widget platformGoogleButton(String clientId, {required ValueChanged<IdCredential> onCredential, required ValueChanged<Object> onError}) =>
    _WebGoogleButton(clientId: clientId, onCredential: onCredential, onError: onError);

class _WebGoogleButton extends StatefulWidget {
  const _WebGoogleButton({required this.clientId, required this.onCredential, required this.onError});
  final String clientId;
  final ValueChanged<IdCredential> onCredential;
  final ValueChanged<Object> onError;

  @override
  State<_WebGoogleButton> createState() => _WebGoogleButtonState();
}

class _WebGoogleButtonState extends State<_WebGoogleButton> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _onCredential = widget.onCredential;
  }

  @override
  void didUpdateWidget(_WebGoogleButton old) {
    super.didUpdateWidget(old);
    _onCredential = widget.onCredential;
  }

  @override
  void dispose() {
    if (_onCredential == widget.onCredential) _onCredential = null;
    super.dispose();
  }

  Future<void> _render(web.HTMLElement el) async {
    try {
      await _ensureScript();
    } on Object {
      if (mounted) setState(() => _failed = true);
      return;
    }
    // Rendered into a detached node, GIS draws nothing: wait (bounded) until Flutter attaches the element.
    for (var i = 0; i < 300 && mounted && !el.isConnected; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    final gsi = _gsi();
    if (!mounted || !el.isConnected || gsi == null) return;
    if (_initializedFor != widget.clientId) {
      _initializedFor = widget.clientId;
      final opts = JSObject()
        ..['client_id'] = widget.clientId.toJS
        ..['itp_support'] = true.toJS
        ..['nonce'] = _nonce.hashed.toJS
        ..['callback'] = ((JSObject response) {
          final credential = response['credential'];
          if (credential != null) _onCredential?.call(IdCredential((credential as JSString).toDart, nonce: _nonce.raw));
        }).toJS;
      gsi.callMethod('initialize'.toJS, opts);
    }
    final dark = web.window.matchMedia('(prefers-color-scheme: dark)').matches;
    final lang = Localizations.maybeLocaleOf(context)?.languageCode == 'en' ? 'en' : 'zh-TW';
    final button = JSObject()
      ..['type'] = 'standard'.toJS
      ..['theme'] = (dark ? 'filled_black' : 'outline').toJS
      ..['size'] = 'large'.toJS
      ..['text'] = 'signin_with'.toJS
      ..['shape'] = 'rectangular'.toJS
      ..['locale'] = lang.toJS
      ..['width'] = 300.toJS;
    gsi.callMethod('renderButton'.toJS, el, button);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Text(AppLocalizations.of(context).googleUnavailable, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant));
    }
    return SizedBox(
      width: 300,
      height: 44,
      child: HtmlElementView.fromTagName(
        tagName: 'div',
        onElementCreated: (el) {
          // GIS's iframe is a light-scheme document; keep the host light so dark pages get no white backing.
          (el as web.HTMLElement).style.colorScheme = 'light';
          scheduleMicrotask(() => _render(el));
        },
      ),
    );
  }
}
