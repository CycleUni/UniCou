import 'package:web/web.dart' as web;

/// Puts [path] in the address's hash, where the App reads its first page, without a new history entry.
void startAt(String path) {
  web.window.history.replaceState(null, '', '${web.window.location.pathname}${web.window.location.search}#$path');
}

/// Loads the demo with [query] (`?…`), relative to its `<base href>`; Back returns here.
void openDemo(String query) => web.window.location.assign(query);
