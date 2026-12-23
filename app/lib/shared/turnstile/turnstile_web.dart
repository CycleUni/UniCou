import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/theme/app_icons.dart';

const _scriptUrl = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

/// The browser runs the challenge itself.
bool get platformTurnstileSupported => true;

Completer<void>? _loading;

Future<void> _ensureScript() {
  if (globalContext.has('turnstile')) return Future.value();
  final pending = _loading;
  if (pending != null) return pending.future;
  final c = _loading = Completer<void>();
  final script = web.HTMLScriptElement()
    ..src = _scriptUrl
    ..async = true;
  script.onload = ((web.Event _) => c.complete()).toJS;
  script.onerror = ((web.Event _) {
    _loading = null;
    c.completeError(StateError('turnstile script failed to load'));
  }).toJS;
  web.document.head!.append(script);
  return c.future;
}

Widget platformTurnstile(String siteKey, ValueChanged<String?> onToken) => _WebTurnstile(siteKey: siteKey, onToken: onToken);

class _WebTurnstile extends StatefulWidget {
  const _WebTurnstile({required this.siteKey, required this.onToken});
  final String siteKey;
  final ValueChanged<String?> onToken;

  @override
  State<_WebTurnstile> createState() => _WebTurnstileState();
}

class _WebTurnstileState extends State<_WebTurnstile> {
  JSAny? _widgetId;
  bool _failed = false;

  /// UniBooks' design: `interaction-only` shows nothing while Cloudflare can verify the visitor by
  /// itself, so the box takes no room until the check needs them (a checkbox or puzzle).
  bool _interactive = false;

  void _setInteractive(bool v) {
    if (mounted && _interactive != v) setState(() => _interactive = v);
  }

  Future<void> _render(web.HTMLElement el) async {
    try {
      await _ensureScript();
    } on Object {
      if (mounted) setState(() => _failed = true);
      return;
    }
    // Flutter hands us the element before it is attached; Turnstile drops its iframe if rendered into a
    // detached node, so wait (bounded) until it is in the document.
    for (var i = 0; i < 300 && mounted && !el.isConnected; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (!mounted) return;
    if (!el.isConnected) {
      // Never attached: no token would ever come and a waiting submit would spin forever — fail instead.
      setState(() => _failed = true);
      widget.onToken(null);
      return;
    }
    final opts = JSObject()
      ..['sitekey'] = widget.siteKey.toJS
      ..['appearance'] = 'interaction-only'.toJS
      ..['before-interactive-callback'] = (() => _setInteractive(true)).toJS
      ..['after-interactive-callback'] = (() => _setInteractive(false)).toJS
      ..['callback'] = ((JSString t) => widget.onToken(t.toDart)).toJS
      ..['expired-callback'] = (() => widget.onToken(null)).toJS
      ..['error-callback'] = (() => widget.onToken(null)).toJS;
    final turnstile = globalContext['turnstile']! as JSObject;
    _widgetId = turnstile.callMethod('render'.toJS, el, opts);
  }

  @override
  void dispose() {
    final id = _widgetId;
    final turnstile = globalContext['turnstile'];
    if (id != null && turnstile != null) (turnstile as JSObject).callMethod('remove'.toJS, id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Icon(AppIcons.circleAlert);
    // Kept in the tree, 1 px tall while invisible: Flutter web never attaches a zero-sized platform view to
    // the page, and Turnstile needs its element in the document to run at all (a 0 px box left the login
    // button spinning with no request sent).
    return ClipRect(
      child: SizedBox(
        width: 300,
        height: _interactive ? 65 : 1,
        child: HtmlElementView.fromTagName(
          tagName: 'div',
          onElementCreated: (el) {
            // Render once the element is in the DOM.
            scheduleMicrotask(() => _render(el as web.HTMLElement));
          },
        ),
      ),
    );
  }
}
