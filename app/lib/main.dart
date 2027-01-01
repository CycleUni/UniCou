import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/analytics/analytics.dart';
import 'core/analytics/analytics_native.dart';
import 'core/auth/session.dart';
import 'core/config/app_config.dart';
import 'core/config/app_version.dart';
import 'core/config/env.dart';
import 'core/l10n/locale.dart';
import 'core/lock_screen/lock_screen_platform.dart';
import 'core/lock_screen/lock_screen_questions.dart';
import 'core/network/api_base.dart';
import 'core/network/retry_policy.dart';
import 'core/notifications/local_notifier.dart';
import 'core/notifications/plugin_local_notifier.dart';
import 'core/platform/app_binding.dart';
import 'core/platform/capabilities.dart';
import 'core/platform/device_id.dart';
import 'core/push/firebase_push_messaging.dart';
import 'core/push/push_messaging.dart';
import 'core/theme/system_bars.dart';
import 'core/theme/theme_mode.dart';
import 'core/theme/web_fonts.dart';
import 'core/update/last_route.dart';
import 'features/seb/seb_lock.dart';
import 'shared/account_center/account_center.dart' show captureAccountCenterReturn, relayAccountCenterReturn;
import 'shared/ui/browser_leave_guard.dart';

Future<void> main() async {
  // Web: the window of a sign-in on CycleUni's page only hands its answer to the page that opened it.
  if (relayAccountCenterReturn()) return;
  AppBinding.ensureInitialized();
  // Before the router listens: a form with unsaved edits is asked first when the browser goes Back.
  BrowserLeaveGuard.install();
  // Release builds keep only the Lucide glyphs the app draws, in every weight's font (see the package docs).
  LucideIcons.forceCompileTimeTreeShaking();
  // Path URLs (no #) relative to <base href> (SDD §16.4); the App Worker's SPA fallback serves deep links.
  usePathUrlStrategy();
  // Web: keep the `?code&state` CycleUni's sign-in page sent the browser back with, before the router moves the address.
  captureAccountCenterReturn();
  unawaited(drawBehindSystemBars());
  // Web only: the CJK font is an asset there (SDD §7.1), fetched alongside the config and registered before the
  // first frame.
  final cjkFont = kIsWeb ? loadWebCjkFont() : null;
  final caps = PlatformCapabilities.current();
  systemLanguageOnly = caps.isMobileApp;
  final languageStore = SharedPrefsLanguageStore();
  final appearanceStore = SharedPrefsAppearanceStore();
  // Asked for at once; with the answer of an earlier start at hand, the first frame does not wait for it.
  final pendingConfig = loadAppConfig(apiBaseUrl(Env.apiBase, Uri.base));
  final ((config, lateConfig), language, appearance, deviceId, appHeader) = (
    await configForStart(pendingConfig, ios: caps.isIos, saved: await savedConfig()),
    await languageStore.load(),
    await appearanceStore.load(),
    await loadDeviceId(),
    await loadAppHeader(),
  );
  // Started again by an update: the page to open (SDD §22.79).
  final savedRoute = kIsWeb ? null : await const LastRouteStore().takeAfterUpdate(version: appHeader, now: DateTime.now());
  await cjkFont;
  runApp(
    ProviderScope(
      retry: appRetry,
      overrides: [
        appConfigSourceProvider.overrideWith(() => AppConfigSource(config, lateConfig)),
        languageStoreProvider.overrideWithValue(languageStore),
        initialLanguageProvider.overrideWithValue(language),
        appearanceStoreProvider.overrideWithValue(appearanceStore),
        initialAppearanceProvider.overrideWithValue(appearance),
        deviceIdProvider.overrideWithValue(deviceId),
        appHeaderProvider.overrideWithValue(appHeader),
        savedRouteProvider.overrideWithValue(savedRoute),
        // Safe Exam Browser / Take a Test open the exam with a one-time sign-in code (web only; Uri.base on a phone has none).
        if (kIsWeb) examLoginCodeProvider.overrideWithValue(examLoginCodeIn(Uri.base)),
        // Inside Safe Exam Browser the App stays on the exam it was opened for (docs/05-seb-api.md §7).
        if (kIsWeb)
          sebLockAtStartProvider.overrideWithValue(sebLockAtStart(inSeb: inSafeExamBrowser(), opened: Uri.base, stored: storedSebLock())),
        // GA4 in the phone apps (Firebase Analytics). The Web App has its own (gtag.js); the desktop apps have none.
        if (caps.isMobileApp)
          analyticsProvider.overrideWith((_) => nativeAnalytics(enabled: Env.name == 'production' && Env.gaMeasurementId.isNotEmpty)),
        // C-FBK-01: FCM on iOS / Android, and FCM web in a browser; it disables itself when Firebase is not configured
        // (the Web App: when the FCM_WEB_* defines are empty or the browser cannot show a push).
        // Desktop apps have no push: Firebase is never started there.
        if (caps.webPush || caps.nativePush) pushMessagingProvider.overrideWithValue(FirebasePushMessaging()),
        // C-FBK-02: class reminders as local notifications (iOS / Android). The web and the desktop apps have none.
        if (caps.localNotifications) localNotifierProvider.overrideWithValue(PluginLocalNotifier()),
        // Pilot: an open question on the lock screen (iOS Live Activity / Android Live Update), off unless built with it.
        if (caps.isMobileApp && lockScreenQuestionEnabled) lockScreenPlatformProvider.overrideWithValue(MethodChannelLockScreen()),
      ],
      child: const UniCouApp(),
    ),
  );
  // Web only: the fonts the first frame does not need (full CJK, serif headings, KaTeX), so they do not hold it up.
  if (kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(loadDeferredWebFonts()));
}
