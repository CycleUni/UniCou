import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n/locale.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/page_ground.dart';
import '../core/theme/system_bars.dart';
import '../features/onboarding/welcome_page.dart';
import '../l10n/gen/app_localizations.dart';
import '../shared/ui/ui.dart';
import 'demo_exams.dart';

/// Whether [page] opens the welcome page: it names neither a side (`?as=`, `?exam=`, `?quit=`) nor a page of the App.
/// `#/` is where the welcome page itself stands, so a reload stays on it.
bool demoShowsWelcome(Uri page) =>
    (!page.fragment.startsWith('/') || page.fragment == '/') &&
    demoStartPath(page.replace(fragment: '')) == null &&
    !WelcomeRole.values.any((r) => r.name == page.queryParameters['as']);

/// The query that opens [role]'s side of the demo.
String demoRoleQuery(WelcomeRole role, {required bool english, required bool banner}) =>
    '?as=${role.name}&lang=${english ? 'en' : 'zh'}${banner ? '' : '&banner=0'}';

/// The query the demo starts over with: the page's own without the side, so that the welcome page asks again. An exam's
/// address keeps its exam.
String demoRestartQuery(Map<String, String> query) {
  final kept = {...query}..remove('as');
  return kept.isEmpty ? '' : '?${Uri(queryParameters: kept).query}';
}

/// The App's own welcome page (features/onboarding/) in front of the demo, without its notifications step: nothing can
/// be sent to a visitor. It stands alone: the App and its course load with the side [start] opens.
class DemoWelcome extends ConsumerStatefulWidget {
  const DemoWelcome({super.key, required this.start});
  final void Function(WidgetRef ref, WelcomeRole role) start;

  @override
  ConsumerState<DemoWelcome> createState() => _DemoWelcomeState();
}

class _DemoWelcomeState extends ConsumerState<DemoWelcome> {
  // A router for one page: with a plain Navigator the browser's back button would stay on it.
  late final _router = GoRouter(
    redirect: (_, state) => state.uri.path == '/' ? null : '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => WelcomePage.demo(onStart: (role) => widget.start(ref, role)),
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: _router,
    scrollBehavior: const UScrollBehavior(),
    builder: (_, child) => SystemBars(child: PageGround(child: child!)),
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    onGenerateTitle: (_) => UDocumentTitle.current,
    locale: ref.watch(languageProvider).locale,
    localeListResolutionCallback: (device, _) => ref.read(languageProvider).locale ?? resolveLocale(device),
    supportedLocales: supportedLocales,
    localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
  );
}
