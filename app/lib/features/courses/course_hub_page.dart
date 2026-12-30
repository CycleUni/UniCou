import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/page_column.dart';
import 'course_badges.dart';
import 'course_models.dart';
import 'course_role_gate.dart';
import 'courses_repository.dart';

/// One contents entry of the hub.
class HubEntry {
  const HubEntry(this.key, this.path, this.label, {this.standalone = false});
  final String key;

  /// Path below `/courses/{id}/`.
  final String path;
  final String Function(AppLocalizations) label;

  /// Opens as its own page above the course frame (its title, back to the hub) instead of switching tabs.
  final bool standalone;
}

/// Entries gathered into the fifth bottom-bar slot on phones. Navigation only: the pages keep their own
/// branches and the backend still refuses what a role may not use. A student's Records section: each entry is its own
/// page, back returns here.
final studentHubEntries = [
  // D29: one named place for the course grade, first in the record; the card itself says whether the
  // teacher has released it yet (D28), so the entry is always here.
  HubEntry('grades', 'hub/grades', (l) => l.gradeTab, standalone: true),
  HubEntry('activities', 'hub/activities', (l) => l.hubActivityResults, standalone: true),
  HubEntry('stats', 'hub/stats', (l) => l.tabStats, standalone: true),
  HubEntry('attendance-mine', 'attendance/mine', (l) => l.hubMyAttendance, standalone: true),
  HubEntry('settings', 'settings', (l) => l.hubSettings),
];
final staffHubEntries = [
  HubEntry('activities', 'activities', (l) => l.hubQuestionBank),
  HubEntry('roster', 'roster', (l) => l.hubRoster),
  HubEntry('stats', 'stats', (l) => l.hubStats),
  HubEntry('alerts', 'stats/alerts', (l) => l.hubAlerts, standalone: true),
  HubEntry('settings', 'settings', (l) => l.hubSettings),
];

/// Branch paths shown through the hub (the fifth bottom slot is selected while one of them is open).
const hubBranchPaths = {'hub', 'activities', 'stats', 'roster', 'settings'};

/// Handout table of contents: name, dotted leader, chevron. No cards, no extra requests.
class CourseHubPage extends ConsumerWidget {
  const CourseHubPage({super.key, required this.courseId});

  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The entries depend on the role: nothing is listed until the course says which one this is.
    return ColoredBox(
      color: context.appColors.paper,
      child: CourseRoleGate(courseId: courseId, builder: (role) => _hub(context, role.isStaff)),
    );
  }

  Widget _hub(BuildContext context, bool staff) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final entries = staff ? staffHubEntries : studentHubEntries;
    return ListView(
      key: const ValueKey('course-hub'),
      padding: const EdgeInsets.symmetric(vertical: 16).clearOfBottom(context),
      children: [
        SectionHeading(staff ? l10n.tabHubStaff : l10n.tabHubStudent, padding: const EdgeInsets.fromLTRB(20, 0, 20, 12)),
        const RuleDivider(),
        for (final e in entries) ...[
          UTappable(
            key: ValueKey('hub-${e.key}'),
            // The inset ground below is the focus cue; the default ring would draw square-ish corners.
            focusRing: false,
            onTap: () => e.standalone ? context.push('/courses/$courseId/${e.path}') : context.go('/courses/$courseId/${e.path}'),
            // The shared inset ground at its defaults (8 inset, dialog corners; the label stays
            // at 20px: 8 inset + 12 padding), matching URow's language instead of no visible
            // state at all. A hub entry is never selected, and focus shows as the ground alone.
            builder: (context, s) => UInsetGround(
              states: s,
              selectedFrame: false,
              focusStyle: UInsetFocusStyle.ground,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      if (e.key == 'roster')
                        _InviteReminder(courseId: courseId, child: _label(context, e.label(l10n)))
                      else
                        _label(context, e.label(l10n)),
                      const SizedBox(width: 8),
                      const Expanded(child: DottedLine()),
                      const SizedBox(width: 8),
                      Icon(AppIcons.chevronRight, size: 20, color: c.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const RuleDivider(),
        ],
      ],
    );
  }
}

/// Large text on a narrow phone: a long name wraps and leaves room for the leader and the arrow.
Widget _label(BuildContext context, String text) => ConstrainedBox(
  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.7),
  child: Text(text, style: Theme.of(context).textTheme.bodyLarge!.copyWith(fontSize: 16, color: context.appColors.ink)),
);

/// The Roster entry with the number of invitations about to expire (staff; nothing on an archived course, where none can be renewed).
class _InviteReminder extends ConsumerWidget {
  const _InviteReminder({required this.courseId, required this.child});
  final String courseId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final archived = ref.watch(courseProvider(courseId)).value?.isArchived ?? false;
    final count = archived ? null : ref.watch(courseBadgesProvider(courseId))?.invitesExpiring;
    return UBadge(count: count, inline: true, child: child);
  }
}

/// A hub entry opened as its own page: the entry's name as the title, back to the hub (also when opened by
/// link, with nothing to pop).
class HubEntryPage extends StatelessWidget {
  const HubEntryPage({super.key, required this.courseId, required this.title, required this.child});
  final String courseId;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => UPage(
    title: Text(title),
    leading: UBackButton(
      onPressed: () => Navigator.of(context).canPop() ? Navigator.of(context).pop() : context.go('/courses/$courseId/hub'),
    ),
    body: PageColumn(child: child),
  );
}
