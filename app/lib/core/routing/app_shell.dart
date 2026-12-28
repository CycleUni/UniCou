import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/friends/friends_repository.dart';
import '../../features/home/home_live.dart';
import '../../features/home/home_repository.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/page.dart' show UHeadEnd;
import '../../shared/widgets/update_views.dart';
import '../../shared/widgets/user_menu.dart';
import '../layout/adaptive_scaffold.dart';
import '../theme/app_icons.dart';
import 'routes.dart';

/// A top-level destination: one StatefulShellRoute branch each, in this order.
class TopDestination {
  const TopDestination(this.path, this.icon, this.selectedIcon, this.label);
  final String path;
  final IconData icon;
  final IconData selectedIcon;
  final String Function(AppLocalizations) label;
}

final topDestinations = [
  TopDestination(Routes.home, AppIcons.house, AppIcons.house, (l) => l.navHome),
  TopDestination(Routes.courses, AppIcons.graduationCap, AppIcons.graduationCap, (l) => l.navCourses),
  TopDestination(Routes.questions, AppIcons.fileQuestionMark, AppIcons.fileQuestionMark, (l) => l.navQuestions),
  TopDestination(Routes.timetable, AppIcons.calendarDays, AppIcons.calendarDays, (l) => l.navTimetable),
];

/// Signed-in frame (SDD §16.5): Home / Courses / Questions / Timetable as a bottom bar on compact and a rail (drawer on
/// large) above that. Each page brings its own app bar, which ends with the account button given here ([UHeadEnd]);
/// course pages and the account page open full screen above this shell.
/// Timetable carries the number of friend requests waiting for an answer (the friends sheet lives there). The count comes
/// with `GET /me/home`, so starting the app does not also load the friends list; once Timetable has loaded that list
/// (answering a request reloads it), its count is the newer one.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // The personal live channel (`/me/live/ws`) is resident for the whole signed-in shell, not
    // only while Home shows: course pages open above this shell, and the socket must stay up
    // there so a notification frame still lights the unread dot in class. HomePage watches the
    // same provider; one socket serves both. No import cycle: home_live imports repositories
    // and core only, never routing.
    ref.watch(homeLiveProvider);
    final requests = ref.watch(friendRequestsSeenProvider) ?? ref.watch(homeProvider.select((s) => s.value?.friendRequests ?? 0));
    // The notification center is not a shell branch and has no sidebar entry: the home header's
    // right-aligned bell (with its unread dot) is the only entry, on phone and desktop alike.
    return AdaptiveScaffold(
      key: const ValueKey('app-shell'),
      selectedIndex: shell.currentIndex,
      // Re-selecting the current destination returns to its first page.
      onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
      destinations: [
        for (final d in topDestinations)
          AdaptiveDestination(
            icon: d.icon,
            selectedIcon: d.selectedIcon,
            label: d.label(l10n),
            badge: d.path == Routes.timetable ? requests : null,
          ),
      ],
      // The account button of every top-level page, on every window size.
      // The update notice is above a phone's bar.
      body: UpdateReadyBar(
        child: UHeadEnd(end: const AccountButton(), child: shell),
      ),
    );
  }
}
