import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/config/env.dart';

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
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0x00000000))
    ..addJavaScriptChannel('UniCou', onMessageReceived: (m) => widget.onToken(m.message.isEmpty ? null : m.message))
    ..loadHtmlString(_page(widget.siteKey), baseUrl: Env.apiBase);

  // siteKey is validated by TurnstileField ([A-Za-z0-9_-]), so it is safe to interpolate.
  static String _page(String siteKey) =>
      '''
<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer></script></head>
<body style="margin:0;display:flex;justify-content:center">
<div class="cf-turnstile" data-sitekey="$siteKey" data-callback="ok" data-expired-callback="no" data-error-callback="no"></div>
<script>function ok(t){UniCou.postMessage(t)}function no(){UniCou.postMessage('')}</script>
</body></html>''';

  @override
  Widget build(BuildContext context) => SizedBox(width: 320, height: 80, child: WebViewWidget(controller: _controller));
}
