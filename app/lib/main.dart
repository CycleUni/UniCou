import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';

void main() {
  // Path URLs (no #) relative to <base href> (SDD §16.4); the App Worker's SPA fallback serves deep links.
  usePathUrlStrategy();
  runApp(const ProviderScope(child: UniCouApp()));
}
