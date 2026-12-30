import 'package:material_ui/material_ui.dart';

import 'page_transitions_common.dart';

const _webPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: AppPageTransitionsBuilder(),
    TargetPlatform.iOS: AppPageTransitionsBuilder(),
    TargetPlatform.macOS: AppPageTransitionsBuilder(),
    TargetPlatform.windows: AppPageTransitionsBuilder(),
    TargetPlatform.linux: AppPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
  },
);

/// Web always uses the paper-slide transition so native Android/iOS gesture code is excluded from web bundles.
PageTransitionsTheme buildAppPageTransitions() => _webPageTransitions;
