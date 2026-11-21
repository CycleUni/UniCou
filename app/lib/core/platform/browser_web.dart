import 'package:web/web.dart' as web;

/// Drops `#token=…` from the address bar and history once it has been read (A-11), so it is not
/// left behind in the history or a shared screenshot.
void clearUrlFragment() {
  final loc = web.window.location;
  if (loc.hash.isEmpty) return;
  web.window.history.replaceState(null, '', '${loc.pathname}${loc.search}');
}
