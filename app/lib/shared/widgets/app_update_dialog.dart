import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/env.dart';
import 'page_reload_stub.dart' if (dart.library.js_interop) 'page_reload_web.dart';

/// How this build gets a newer App (SDD §22.32.5): the Web reloads (the Worker serves the newest build); iOS / Android
/// open their store page when one is configured. Overridden in tests.
class AppUpdater {
  const AppUpdater({required this.web, this.storeUrl = '', this.reload = reloadPage, this.open = _launch});

  /// This build's way: Web, or the store of the platform.
  factory AppUpdater.current() => AppUpdater(
    web: kIsWeb,
    storeUrl: switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => Env.appStoreUrl,
      TargetPlatform.android => Env.playStoreUrl,
      _ => '',
    },
  );

  final bool web;

  /// Empty: no store page configured (the notice only asks to update).
  final String storeUrl;
  final void Function() reload;
  final Future<void> Function(Uri) open;

  static Future<void> _launch(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

final appUpdaterProvider = Provider<AppUpdater>((ref) => AppUpdater.current());
