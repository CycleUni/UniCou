import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/platform/capabilities.dart';
import '../ui/ui.dart';
import 'document_body.dart';
import 'same_site_link.dart';

/// The apps: the document in a web view page above the current one (back returns); in the browser where the app has no
/// web view (Windows).
void openDocument(BuildContext context, String url, String title) {
  if (!PlatformCapabilities.current().webView) {
    launchUrl(browserUrl(Uri.parse(url)), mode: LaunchMode.externalApplication);
    return;
  }
  _push(context, url, title);
}

/// The same page as a view, for a page of the app that has more than the document on it; null where [openDocument] opens
/// the browser.
Widget? documentView(String url, String title) =>
    url.isNotEmpty && PlatformCapabilities.current().webView ? _DocumentView(url: url, title: title) : null;

void _push(BuildContext context, String url, String title, {bool linked = false}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => _DocumentPage(url: url, title: title, linked: linked),
  ),
);

class _DocumentPage extends StatefulWidget {
  const _DocumentPage({required this.url, required this.title, this.linked = false});
  final String url;
  final String title;

  /// Reached by a link: shows the page's own title once it has one, [title] (the page it came from) until then.
  final bool linked;

  @override
  State<_DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<_DocumentPage> {
  String? _pageTitle;

  @override
  Widget build(BuildContext context) => UPage(
    title: Text(_pageTitle ?? widget.title),
    body: _DocumentView(
      url: widget.url,
      title: widget.title,
      onTitle: widget.linked ? (title) => setState(() => _pageTitle = title) : null,
    ),
  );
}

class _DocumentView extends StatefulWidget {
  const _DocumentView({required this.url, required this.title, this.onTitle});
  final String url;
  final String title;

  /// Told the page's own title once it has one.
  final ValueChanged<String>? onTitle;

  @override
  State<_DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<_DocumentView> {
  String? _pageTitle;

  /// The web view's load progress (0–100), until the page has finished.
  int _progress = 0;
  bool _loading = true;

  /// Navigations before the first page finishes are the load itself (redirects included); later ones are links.
  bool _loaded = false;

  late final WebViewController _controller = WebViewController()
    // The documents are our own help centre (VitePress): its script sets embed mode and turns links into
    // navigations, which open elsewhere rather than in this page.
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          if (!_loaded || !request.isMainFrame) return NavigationDecision.navigate;
          _follow(Uri.parse(request.url));
          return NavigationDecision.prevent;
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) async {
          _loaded = true;
          if (mounted) setState(() => _loading = false);
          if (widget.onTitle == null) return;
          // "Page | Site": the page's part.
          final title = (await _controller.getTitle())?.split(' | ').first.trim();
          if (!mounted || title == null || title.isEmpty) return;
          _pageTitle = title;
          widget.onTitle?.call(title);
        },
      ),
    )
    ..loadRequest(Uri.parse(widget.url));

  void _follow(Uri link) {
    final inApp = sameSiteLink(Uri.parse(widget.url), link);
    if (inApp != null) {
      _push(context, inApp.toString(), _pageTitle ?? widget.title, linked: true);
    } else {
      launchUrl(link, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The app's ground while the page loads, not the web view's white. The plugin throws for it on macOS.
    if (PlatformCapabilities.current().isMobileApp) _controller.setBackgroundColor(Theme.of(context).scaffoldBackgroundColor);
  }

  @override
  Widget build(BuildContext context) => DocumentBody(
    loading: _loading,
    progress: _progress > 0 ? _progress / 100 : null,
    child: WebViewWidget(controller: _controller),
  );
}
