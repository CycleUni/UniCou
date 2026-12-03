import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/friends/friends_repository.dart';
import '../../l10n/gen/app_localizations.dart';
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
  TopDestination(Routes.timetable, AppIcons.calendarDays, AppIcons.calendarDays, (l) => l.navTimetable),
  TopDestination(Routes.me, AppIcons.circleUser, AppIcons.circleUser, (l) => l.navAccount),
];

/// Signed-in frame (SDD §16.5): 首頁 / 課程 / 課表 / 帳號 as a bottom bar on compact and a rail (drawer on
/// large) above that. Each page brings its own app bar; course pages open full screen above this shell.
/// 課表 carries the number of friend requests waiting for an answer (the friends sheet lives there).
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final requests = ref.watch(friendsProvider.select((s) => s.value?.incomingCount ?? 0));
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
      userMenu: const UserMenuButton(),
      body: shell,
    );
  }
}
