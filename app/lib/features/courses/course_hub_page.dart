import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// One contents entry of the hub.
class HubEntry {
  const HubEntry(this.key, this.path, this.label);
  final String key;

  /// Path below `/courses/{id}/`.
  final String path;
  final String Function(AppLocalizations) label;
}

/// Entries gathered into the fifth bottom-bar slot on phones. Navigation only: the pages keep their own
/// branches and the backend still refuses what a role may not use.
final studentHubEntries = [
  HubEntry('activities', 'activities', (l) => l.hubActivityResults),
  HubEntry('stats', 'stats', (l) => l.hubMyStats),
  HubEntry('discussions', 'discussions', (l) => l.hubDiscussions),
  HubEntry('attendance-mine', 'attendance/mine', (l) => l.hubMyAttendance),
];
final staffHubEntries = [
  HubEntry('activities', 'activities', (l) => l.hubQuestionBank),
  HubEntry('roster', 'roster', (l) => l.hubRoster),
  HubEntry('discussions', 'discussions', (l) => l.hubDiscussions),
  HubEntry('stats', 'stats', (l) => l.hubStats),
  HubEntry('alerts', 'stats/alerts', (l) => l.hubAlerts),
  HubEntry('settings', 'settings', (l) => l.hubSettings),
];

/// Branch paths shown through the hub (the fifth bottom slot is selected while one of them is open).
const hubBranchPaths = {'hub', 'activities', 'stats', 'roster', 'settings', 'discussions'};

/// Handout table of contents: name, dotted leader, chevron. No cards, no extra requests.
class CourseHubPage extends ConsumerWidget {
  const CourseHubPage({super.key, required this.courseId});

  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Staff until the role is known, like the shell.
    final staff = ref.watch(courseProvider(courseId)).value?.role != CourseRole.student;
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final entries = staff ? staffHubEntries : studentHubEntries;
    return ColoredBox(
      color: c.paper,
      child: ListView(
        key: const ValueKey('course-hub'),
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          SectionHeading(staff ? l10n.tabHubStaff : l10n.tabHubStudent, padding: const EdgeInsets.fromLTRB(20, 0, 20, 12)),
          const RuleDivider(),
          for (final e in entries) ...[
            UTappable(
              key: ValueKey('hub-${e.key}'),
              onTap: () => context.go('/courses/$courseId/${e.path}'),
              builder: (context, s) => ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Text(e.label(l10n), style: Theme.of(context).textTheme.bodyLarge!.copyWith(fontSize: 16, color: c.ink)),
                      const SizedBox(width: 8),
                      const Expanded(child: DottedLine()),
                      const SizedBox(width: 8),
                      Icon(AppIcons.chevronRight, size: 20, color: c.muted),
                    ],
                  ),
                ),
              ),
            ),
            const RuleDivider(),
          ],
        ],
      ),
    );
  }
}
