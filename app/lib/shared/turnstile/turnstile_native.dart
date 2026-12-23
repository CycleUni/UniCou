import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/config/env.dart';
import '../../core/platform/capabilities.dart';

/// Whether the challenge can run here: it needs a web view.
bool get platformTurnstileSupported => PlatformCapabilities.current().webView;

Widget platformTurnstile(String siteKey, ValueChanged<String?> onToken) => _NativeTurnstile(siteKey: siteKey, onToken: onToken);

/// A-09: the challenge runs in a WebView page served as the API origin (that host must be on the
/// widget's hostname allow-list); tokens come back over a JavaScript channel.
class _NativeTurnstile extends StatefulWidget {
  const _NativeTurnstile({required this.siteKey, required this.onToken});
  final String siteKey;
  final ValueChanged<String?> onToken;

  @override
  State<_NativeTurnstile> createState() => _NativeTurnstileState();
}

class _NativeTurnstileState extends State<_NativeTurnstile> {
  /// UniBooks' design: `interaction-only` shows nothing while Cloudflare can verify the visitor by
  /// itself, so the view takes (almost) no room until the check needs them.
  bool _interactive = false;

  late final WebViewController _controller = _transparent(WebViewController())
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel('UniCou', onMessageReceived: (m) => widget.onToken(m.message.isEmpty ? null : m.message))
    ..addJavaScriptChannel(
      'UniCouView',
      onMessageReceived: (m) {
        final v = m.message == 'show';
        if (mounted && _interactive != v) setState(() => _interactive = v);
      },
    )
    // The page or Cloudflare's script failing to load must end a waiting submit (it would spin forever otherwise).
    ..setNavigationDelegate(
      NavigationDelegate(
        // Only Cloudflare's challenge and our own origin may load in this WebView (it has JS channels).
        onNavigationRequest: (r) {
          final host = Uri.tryParse(r.url)?.host ?? '';
          final ok = r.url == 'about:blank' || host == 'challenges.cloudflare.com' || host == Uri.parse(Env.apiBase).host;
          return ok ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) widget.onToken(null);
        },
      ),
    )
    ..loadHtmlString(_page(widget.siteKey), baseUrl: Env.apiBase);

  /// macOS web views cannot change their background (the plugin throws).
  static WebViewController _transparent(WebViewController c) {
    if (PlatformCapabilities.current().isMobileApp) c.setBackgroundColor(const Color(0x00000000));
    return c;
  }

  // siteKey is validated by TurnstileField ([A-Za-z0-9_-]), so it is safe to interpolate.
  static String _page(String siteKey) =>
      '''
<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer onerror="no()"></script></head>
<body style="margin:0;display:flex;justify-content:center">
<div class="cf-turnstile" data-sitekey="$siteKey" data-appearance="interaction-only" data-callback="ok" data-expired-callback="no" data-error-callback="no" data-before-interactive-callback="show" data-after-interactive-callback="hide"></div>
<script>function ok(t){UniCou.postMessage(t)}function no(){UniCou.postMessage('')}function show(){UniCouView.postMessage('show')}function hide(){UniCouView.postMessage('hide')}</script>
</body></html>''';

  @override
  // 1 px, not 0, while hidden: a zero-size WebView may be paused by the platform and never finish the check.
  Widget build(BuildContext context) => ClipRect(
    child: SizedBox(
      width: 320,
      height: _interactive ? 80 : 1,
      child: WebViewWidget(controller: _controller),
    ),
  );
}
