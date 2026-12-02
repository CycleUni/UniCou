import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/config/env.dart';
import 'core/l10n/locale.dart';
import 'core/network/api_base.dart';
import 'core/network/providers.dart';
import 'core/platform/browser_stub.dart' if (dart.library.js_interop) 'core/platform/browser_web.dart';
import 'core/platform/device_id.dart';
import 'core/push/firebase_push_messaging.dart';
import 'core/push/push_messaging.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Release builds keep only the Lucide glyphs the app draws, in every weight's font (see the package docs).
  LucideIcons.forceCompileTimeTreeShaking();
  // Path URLs (no #) relative to <base href> (SDD §16.4); the App Worker's SPA fallback serves deep links.
  usePathUrlStrategy();
  // Read the link token before the router (and its redirects) can drop the fragment.
  final fragment = Uri.base.fragment;
  clearUrlFragment();
  final languageStore = SharedPrefsLanguageStore();
  final (config, language, deviceId) = (
    await loadAppConfig(apiBaseUrl(Env.apiBase, Uri.base)),
    await languageStore.load(),
    await loadDeviceId(),
  );
  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        webAuthModeProvider.overrideWithValue(config.webAuthMode),
        launchFragmentProvider.overrideWithValue(fragment),
        languageStoreProvider.overrideWithValue(languageStore),
        initialLanguageProvider.overrideWithValue(language),
        deviceIdProvider.overrideWithValue(deviceId),
        // C-FBK-01: FCM on iOS / Android; it disables itself when Firebase is not configured. No push on Web.
        if (!kIsWeb) pushMessagingProvider.overrideWithValue(FirebasePushMessaging()),
      ],
      child: const UniCouApp(),
    ),
  );
}
