import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/ui.dart';

/// iOS / Android: the document in a web view page above the current one (back returns).
void openDocument(BuildContext context, String url, String title) => _push(context, url, title);

void _push(BuildContext context, String url, String title, {bool linked = false}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => _DocumentPage(url: url, title: title, linked: linked),
  ),
);

/// Where a link followed from [page] opens: a page of the same site stays in the app, as a new page that keeps
/// [page]'s query (the site's embed mode and theme); anything else (another site, mail) returns null and goes to
/// the system browser or app.
Uri? sameSiteLink(Uri page, Uri link) {
  if (link.scheme != page.scheme || link.host != page.host || link.port != page.port) return null;
  if (!page.hasQuery) return link;
  return link.replace(queryParameters: {...page.queryParameters, ...link.queryParameters});
}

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
        onPageFinished: (_) async {
          _loaded = true;
          if (!widget.linked) return;
          // "Page | Site": the page's part.
          final title = (await _controller.getTitle())?.split(' | ').first.trim();
          if (mounted && title != null && title.isNotEmpty) setState(() => _pageTitle = title);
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
    // The app's ground while the page loads, not the web view's white.
    _controller.setBackgroundColor(Theme.of(context).scaffoldBackgroundColor);
  }

  @override
  Widget build(BuildContext context) => UPage(
    title: Text(_pageTitle ?? widget.title),
    body: WebViewWidget(controller: _controller),
  );
}
