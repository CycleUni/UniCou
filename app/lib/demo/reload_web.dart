import 'package:web/web.dart' as web;

import 'demo_welcome.dart';

/// Loads the demo again from its first page, with what [demoRestartQuery] keeps of the query it was opened with.
void reloadDemo() {
  web.window.history.replaceState(null, '', '${web.window.location.pathname}${demoRestartQuery(Uri.base.queryParameters)}');
  web.window.location.reload();
}
