import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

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
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AdaptiveScaffold(
      key: const ValueKey('app-shell'),
      selectedIndex: shell.currentIndex,
      // Re-selecting the current destination returns to its first page.
      onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
      destinations: [
        for (final d in topDestinations) AdaptiveDestination(icon: d.icon, selectedIcon: d.selectedIcon, label: d.label(l10n)),
      ],
      userMenu: const UserMenuButton(),
      body: shell,
    );
  }
}
