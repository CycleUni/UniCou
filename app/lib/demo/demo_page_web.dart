import 'package:web/web.dart' as web;

/// Puts [path] in the address's hash, where the App reads its first page, without a new history entry.
void startAt(String path) {
  web.window.history.replaceState(null, '', '${web.window.location.pathname}${web.window.location.search}#$path');
}

/// Loads the demo with [query] (`?…`), relative to its `<base href>`.
void openDemo(String query) => web.window.location.assign(query);

/// The same in a new tab: this page keeps what was changed in it, and a page inside the help centre's frame could not
/// go full screen.
void openDemoTab(String query) => web.window.open(query, '_blank', 'noopener');
