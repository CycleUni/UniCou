import 'package:web/web.dart' as web;

/// Loads the demo again from its first page, with the query it was opened with (language, side, banner).
void reloadDemo() {
  web.window.history.replaceState(null, '', '${web.window.location.pathname}${web.window.location.search}');
  web.window.location.reload();
}
