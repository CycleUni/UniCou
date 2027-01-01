import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/activities/activities_routes.dart';
import '../../features/auth/account_routes.dart';
import '../../features/auth/auth_routes.dart';
import '../../features/courses/courses_routes.dart';
import '../../features/friends/friends_routes.dart';
import '../../features/home/home_routes.dart';
import '../../features/notifications/notifications_routes.dart';
import '../../features/onboarding/onboarding_routes.dart';
import '../../features/questions/questions_routes.dart';
import '../../features/seb/exam_browser.dart';
import '../../features/seb/seb_lock.dart';
import '../../features/seb/seb_routes.dart';
import '../../features/study/study_routes.dart';
import '../../features/timetable/timetable_routes.dart';
import '../../shared/widgets/update_views.dart';
import '../auth/auth_state.dart';
import '../auth/session.dart';
import '../layout/selection_gate.dart';
import '../update/last_route.dart';
import 'app_shell.dart';
import 'finish_pushes.dart';
import 'first_page.dart';
import 'guards.dart';
import 'routes.dart';

/// Fetches the routes' deferred pages now (tests: see `preloadSebGateParts`).
@visibleForTesting
Future<void> preloadDeferredRoutes() => preloadActivityRoutes();

/// How often one account took over from another without a sign-out between them: the App opened on a saved account, and the server
/// says that somebody else is signed in on this browser.
final accountSwitchesProvider = NotifierProvider<AccountSwitches, int>(AccountSwitches.new);

class AccountSwitches extends Notifier<int> {
  @override
  int build() {
    ref.listen(authStateProvider, (prev, next) {
      if (prev is SignedIn && next is SignedIn && prev.userId != next.userId) state++;
    });
    return 0;
  }
}

/// The app's router: redirects and the top-level shell live here; every route itself is declared by its feature
/// (`features/<name>/*_routes.dart`) and only composed below. Paths are pinned by `test/core/routing/route_paths_test.dart`.
///
/// Made anew when one account takes over from another ([accountSwitchesProvider]). Its navigator keys are new then, so nothing of
/// the first person's pages stays: not what was typed, no dialog, and no tab kept behind the one in front.
final routerProvider = Provider<GoRouter>((ref) {
  // Root navigator: course pages sit above the top-level shell, full-screen pages (projector) above the
  // course shell.
  final switched = ref.watch(accountSwitchesProvider) > 0;
  final rootNavigatorKey = GlobalKey<NavigatorState>();
  final refresh = ValueNotifier<int>(0);
  ref.listen(authStateProvider, (_, _) => refresh.value++);
  ref.listen(sebLockProvider, (_, _) => refresh.value++);
  ref.listen(openBookExamsProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: switched ? Routes.home : Routes.splash,
    // Not the address the App was opened at, which was the first person's.
    overridePlatformDefaultLocation: switched,
    observers: [FirstPage()],
    refreshListenable: refresh,
    // Inside Safe Exam Browser the App stays on its exam first (seb_lock.dart), then the usual sign-in rules apply.
    redirect: (context, state) {
      final auth = ref.read(authStateProvider);
      final exam = auth is SignedIn ? auth.examSession : null;
      final to =
          sebLockRedirect(ref.read(sebLockProvider), state.uri) ??
          redirectFor(
            auth,
            state.uri,
            forgetTarget: const {SessionNotice.signedOut, SessionNotice.signOutOwed}.contains(ref.read(sessionNoticeProvider)),
            examEnded: ref.read(sessionNoticeProvider) == SessionNotice.examEnded,
            examBrowser: ref.read(examBrowserProvider),
            examOpenBook: exam != null && ref.read(openBookExamsProvider).contains(exam.activityId),
          );
      if (auth is! SignedIn) return to;
      // Started again by an update: the page it was on instead of Home (SDD §22.79). Its own rules run on the way.
      return ref.read(routeRestoreProvider).landing(auth, home: state.uri.path == Routes.splash && to == Routes.home) ?? to;
    },
    // A link to a page this version does not have.
    errorBuilder: (_, _) => const UpdateNeededPage(),
    routes: [
      ...authRoutes(),
      ...sebRoutes(),
      teacherFaqRoute,
      accountRoute,
      studyRoute,
      notificationsRoute,
      profileRoute,
      sharedQuestionsRoute,
      // Top level (SDD §16.5): Home / Courses / Questions / Timetable, each branch keeping its own state.
      StatefulShellRoute(
        navigatorContainerBuilder: selectionGatedBranches,
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [homeBranch(), coursesBranch(rootNavigatorKey), questionsBranch(rootNavigatorKey), timetableBranch()],
      ),
    ],
  );
  finishPushesClosedByBrowser(router);
  return router;
});
