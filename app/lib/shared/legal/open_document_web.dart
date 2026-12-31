import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../../core/config/env.dart';
import '../ui/ui.dart';
import 'document_body.dart';
import 'same_site_link.dart';

/// Web: a help-centre page in an app page above the current one (an iframe, back returns), as on iOS / Android.
/// A document on another site, which may refuse to be framed, opens in a new tab.
void openDocument(BuildContext context, String url, String title) => _open(context, url, title);

void _open(BuildContext context, String url, String title, {bool linked = false}) {
  if (!_framed(url)) {
    _newTab(browserUrl(Uri.parse(url)).toString());
    return;
  }
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => _DocumentPage(url: url, title: title, linked: linked),
    ),
  );
}

/// The same page as a view, for a page of the app that has more than the document on it; null where [openDocument] opens a tab.
Widget? documentView(String url, String title) => _framed(url) ? _DocumentView(url: url, title: title) : null;

bool _framed(String url) => !Env.demo && Env.aboutBase.isNotEmpty && Uri.parse(url).origin == Uri.parse(Env.aboutBase).origin;

void _newTab(String url) => web.window.open(url, '_blank', 'noopener');

class _DocumentPage extends StatefulWidget {
  const _DocumentPage({required this.url, required this.title, this.linked = false});
  final String url;
  final String title;

  /// Reached by a link: shows the page's own title once the page sends it, [title] (the page it came from) until then.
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

  /// Told the page's own title once the page sends it.
  final ValueChanged<String>? onTitle;

  @override
  State<_DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<_DocumentView> {
  web.HTMLIFrameElement? _frame;
  String? _pageTitle;

  /// Until the frame's load event: a frame does not report its progress.
  bool _loading = true;

  /// In embed mode the help centre does not follow a link inside the frame: it posts `{type: 'uc-link', href}` to
  /// this page, which opens it like the native web view does (a new app page on the same site, else a new tab).
  /// It also posts `{type: 'uc-title', title}` once loaded, the title a native web view reads itself.
  late final JSFunction _onMessage = ((web.MessageEvent e) {
    final frame = _frame;
    if (frame == null || !e.source.strictEquals(frame.contentWindow).toDart) return;
    final data = e.data.dartify();
    if (data is! Map) return;
    switch ((data['type'], data['href'], data['title'])) {
      case ('uc-link', final String href, _):
        final link = Uri.parse(href);
        final inApp = sameSiteLink(Uri.parse(widget.url), link);
        if (inApp != null) {
          _open(context, inApp.toString(), _pageTitle ?? widget.title, linked: true);
        } else {
          _newTab(link.toString());
        }
      case ('uc-title', _, final String title) when widget.onTitle != null && title.isNotEmpty:
        _pageTitle = title;
        widget.onTitle!(title);
    }
  }).toJS;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _onMessage);
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _onMessage);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DocumentBody(
    loading: _loading,
    child: HtmlElementView.fromTagName(
      tagName: 'iframe',
      onElementCreated: (el) {
        final frame = (el as web.HTMLIFrameElement)
          ..src = widget.url
          ..title = widget.title;
        frame.style
          ..border = '0'
          ..width = '100%'
          ..height = '100%';
        frame.addEventListener(
          'load',
          ((web.Event _) {
            if (mounted) setState(() => _loading = false);
          }).toJS,
        );
        _frame = frame;
      },
    ),
  );
}
