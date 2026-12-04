import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../ui/ui.dart';

/// iOS / Android: the document in a web view page above the current one (back returns).
void openDocument(BuildContext context, String url, String title) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => _DocumentPage(url: url, title: title),
  ),
);

class _DocumentPage extends StatefulWidget {
  const _DocumentPage({required this.url, required this.title});
  final String url;
  final String title;

  @override
  State<_DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<_DocumentPage> {
  late final WebViewController _controller = WebViewController()
    // The documents are our own help centre (VitePress): its script sets embed mode and follows its links.
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..loadRequest(Uri.parse(widget.url));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The app's ground while the page loads, not the web view's white.
    _controller.setBackgroundColor(Theme.of(context).scaffoldBackgroundColor);
  }

  @override
  Widget build(BuildContext context) => UPage(
    title: Text(widget.title),
    body: WebViewWidget(controller: _controller),
  );
}
