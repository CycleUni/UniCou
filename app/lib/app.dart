import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/analytics/analytics_tracking.dart';
import 'core/l10n/locale.dart' as l10n;
import 'core/l10n/locale_sync.dart';
import 'core/push/push_service.dart';
import 'core/routing/router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/teacher_application.dart';
import 'features/notice/site_notice.dart';
import 'features/outbox/outbox.dart';
import 'features/timetable/class_reminders.dart';
import 'l10n/gen/app_localizations.dart';
import 'shared/ui/ui.dart';

/// Root widget: router, themes, zh_TW / en localisation (user choice or device language).
class UniCouApp extends ConsumerWidget {
  const UniCouApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // C-AUTH-05: account language ⇄ UI language.
    ref.watch(localeSyncProvider);
    // C-FBK-01: device token registration and notification deep links.
    ref.watch(pushServiceProvider);
    // C-FBK-02: class reminders scheduled on the device, kept in step with the timetable.
    ref.watch(classRemindersProvider);
    // SDD §22.33: a waiting teacher application is re-read on resume; an approval reloads the course list.
    ref.watch(teacherApplicationSyncProvider);
    // SDD §22.47: hand-ins, answers and check-ins still owed to the server are resent from anywhere in the app.
    ref.listen(outboxProvider, (_, _) {});
    // Web analytics (GA4 / Clarity, like UniBooks): page views and the signed-in user.
    ref.watch(analyticsTrackingProvider);
    return MaterialApp.router(
      routerConfig: ref.watch(routerProvider),
      scaffoldMessengerKey: ref.watch(rootMessengerKeyProvider),
      // One look and scroll feel on every platform (lib/shared/ui).
      scrollBehavior: const UScrollBehavior(),
      // SDD §22.50.2: the platform's notice sits above every page.
      builder: (context, child) => SiteNoticeFrame(child: child ?? const SizedBox.shrink()),
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: ref.watch(l10n.languageProvider).locale,
      localeListResolutionCallback: (device, _) => l10n.resolveLocale(device),
      supportedLocales: l10n.supportedLocales,
      // `.delegates` (plural) also registers the matching Cupertino localisations.
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
    );
  }
}
