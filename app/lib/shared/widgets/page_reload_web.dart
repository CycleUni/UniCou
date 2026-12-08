import 'package:web/web.dart' as web;

/// Web: load the page again — the Worker serves the newest App (SDD §22.32.5).
void reloadPage() => web.window.location.reload();
