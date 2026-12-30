import 'package:material_ui/material_ui.dart';

import 'page_transitions_native.dart' if (dart.library.js_interop) 'page_transitions_web.dart' as platform;

export 'page_transitions_common.dart' show AppPageTransitionsBuilder;

/// Platform-scoped page transitions for the active target.
PageTransitionsTheme buildAppPageTransitions() => platform.buildAppPageTransitions();
