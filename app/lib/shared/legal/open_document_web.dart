import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

/// Web: the document in a new tab (it is its own site).
void openDocument(BuildContext context, String url, String title) => web.window.open(url, '_blank', 'noopener');
