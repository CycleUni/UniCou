import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/activity/activity_monitor.dart';
import 'core/analytics/analytics_tracking.dart';
import 'core/auth/session.dart';
import 'core/l10n/locale.dart' as l10n;
import 'core/l10n/locale_sync.dart';
import 'core/layout/ios_fold.dart';
import 'core/platform/desktop_shell.dart';
import 'core/push/push_service.dart';
import 'core/routing/router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/page_ground.dart';
import 'core/theme/system_bars.dart';
import 'core/theme/theme_mode.dart';
import 'core/update/app_updates.dart';
import 'features/auth/teacher_application.dart';
import 'features/notice/site_notice.dart';
import 'features/outbox/outbox.dart';
import 'features/timetable/class_reminders.dart';
import 'l10n/gen/app_localizations.dart';
import 'shared/ui/ui.dart';
import 'shared/widgets/update_views.dart';

/// Root widget: router, themes, zh_TW / en localisation (user choice or device language).
class UniCouApp extends ConsumerWidget {
  const UniCouApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // C-AUTH-05: account language ⇄ UI language.
    ref.watch(localeSyncProvider);
    // SDD §6.2: on the web, a sign-out that has not reached the server is sent again.
    ref.watch(owedSignOutProvider);
    // C-FBK-01: device token registration and notification deep links.
    ref.watch(pushServiceProvider);
    // C-FBK-02: class reminders scheduled on the device, kept in step with the timetable.
    ref.watch(classRemindersProvider);
    // SDD §22.78: from the start, so that nothing is retried by itself while the app is hidden, offline or idle.
    ref.watch(activityMonitorProvider);
    // SDD §22.33: a waiting teacher application is re-read on resume; an approval reloads the course list.
    ref.watch(teacherApplicationSyncProvider);
    // SDD §22.47: hand-ins, answers and check-ins still owed to the server are resent from anywhere in the app.
    ref.listen(outboxProvider, (_, _) {});
    // SDD §22.79: Google Play's in-app updates, and the page to come back to after one.
    ref.listen(appUpdatesProvider, (_, _) {});
    // SDD §22.83: the desktop apps' menu commands, dropped files and Finder / Explorer.
    ref.watch(desktopShellProvider);
    // Web analytics (GA4 / Clarity, like UniBooks): page views and the signed-in user.
    ref.watch(analyticsTrackingProvider);
    final chosen = ref.watch(l10n.languageProvider).locale;
    return MaterialApp.router(
      routerConfig: ref.watch(routerProvider),
      scaffoldMessengerKey: ref.watch(rootMessengerKeyProvider),
      // One look and scroll feel on every platform (lib/shared/ui).
      scrollBehavior: const UScrollBehavior(),
      // SDD §22.50.2: the platform's notice sits above every page. UPageSelection at the root makes
      // text selectable/copyable everywhere with a mouse (Flutter Web text is not selectable by default);
      // the student exam page opts out locally with SelectionContainer.disabled. SelectableRegion
      // requires an Overlay ancestor (its toolbar/handles live there) and MaterialApp.builder sits
      // above the Navigator's Overlay, so provide one here whose OverlayEntry reads the latest child
      // through an InheritedWidget instead of closing over `initialEntries` on first mount.
      // SDD §22.84: where an iPhone or iPad folds, which Flutter's iOS engine does not say.
      builder: (context, child) => IosFold(
        child: SystemBars(
          child: PageGround(child: _RootSelectionOverlay(child: child ?? const SizedBox.shrink())),
        ),
      ),
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      // D54: follow the system unless the user pinned light / dark on this device.
      themeMode: ref.watch(appearanceProvider).themeMode,
      onGenerateTitle: (_) => UDocumentTitle.current,
      locale: chosen,
      // A fixed choice comes here too, as the one entry of `device`: the browser must not have a say in it.
      localeListResolutionCallback: (device, _) => chosen ?? l10n.resolveLocale(device),
      supportedLocales: l10n.supportedLocales,
      // `.delegates` (plural) also registers the matching Cupertino localisations.
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
    );
  }
}

class _RootSelectionScope extends InheritedWidget {
  const _RootSelectionScope({required this.page, required super.child});

  final Widget page;

  static Widget of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_RootSelectionScope>()!.page;

  @override
  bool updateShouldNotify(_RootSelectionScope oldWidget) => oldWidget.page != page;
}

class _RootSelectionOverlay extends StatefulWidget {
  const _RootSelectionOverlay({required this.child});

  final Widget child;

  @override
  State<_RootSelectionOverlay> createState() => _RootSelectionOverlayState();
}

class _RootSelectionOverlayState extends State<_RootSelectionOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => SiteNoticeFrame(
      child: UPageSelection(child: UpdateRequiredGate(child: _RootSelectionScope.of(context))),
    ),
  );

  @override
  Widget build(BuildContext context) => _RootSelectionScope(
    page: widget.child,
    child: Overlay(initialEntries: [_entry]),
  );
}
