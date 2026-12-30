import 'package:flutter/foundation.dart' show kDebugMode, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'page_transitions_android.dart';
import 'page_transitions_common.dart';
import 'page_transitions_cupertino.dart';

const _debugPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: AndroidPageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoAppPageTransitionsBuilder(allowContentGesture: true),
    TargetPlatform.macOS: CupertinoAppPageTransitionsBuilder(),
    TargetPlatform.windows: AppPageTransitionsBuilder(),
    TargetPlatform.linux: AppPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
  },
);

/// Returns all platform builders in debug mode (so tests and platform toggles work), and only the
/// active platform's builder in release/profile builds so AOT tree-shakes unused platform code.
PageTransitionsTheme buildAppPageTransitions() {
  if (kDebugMode) return _debugPageTransitions;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => const PageTransitionsTheme(builders: {TargetPlatform.android: AndroidPageTransitionsBuilder()}),
    TargetPlatform.iOS => const PageTransitionsTheme(
      builders: {TargetPlatform.iOS: CupertinoAppPageTransitionsBuilder(allowContentGesture: true)},
    ),
    TargetPlatform.macOS => const PageTransitionsTheme(builders: {TargetPlatform.macOS: CupertinoAppPageTransitionsBuilder()}),
    TargetPlatform.windows => const PageTransitionsTheme(builders: {TargetPlatform.windows: AppPageTransitionsBuilder()}),
    TargetPlatform.linux => const PageTransitionsTheme(builders: {TargetPlatform.linux: AppPageTransitionsBuilder()}),
    TargetPlatform.fuchsia => const PageTransitionsTheme(builders: {TargetPlatform.fuchsia: AppPageTransitionsBuilder()}),
  };
}
