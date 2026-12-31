import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import 'course_badges.dart';
import 'course_models.dart';
import 'course_role_gate.dart';
import 'courses_repository.dart';

/// One contents entry of the hub.
class HubEntry {
  const HubEntry(this.key, this.path, this.label, {this.standalone = false, this.icon, this.hint});
  final String key;

  /// Path below `/courses/{id}/`.
  final String path;
  final String Function(AppLocalizations) label;

  /// Opens as its own page above the course frame (its title, back to the hub) instead of switching tabs.
  final bool standalone;

  /// The staff's entries: what the page is for, in one line, and its icon.
  final IconData? icon;
  final String Function(AppLocalizations)? hint;
}

/// Navigation only: the pages keep their own branches and the backend still refuses what a role may not use.
/// A student's Records section, the last slot on phones: each entry is its own page, back returns here.
final studentHubEntries = [
  // D29: one named place for the course grade, first in the record; the card itself says whether the
  // teacher has released it yet (D28), so the entry is always here.
  HubEntry('grades', 'hub/grades', (l) => l.gradeTab, standalone: true),
  HubEntry('activities', 'hub/activities', (l) => l.hubActivityResults, standalone: true),
  HubEntry('stats', 'hub/stats', (l) => l.tabStats, standalone: true),
  HubEntry('attendance-mine', 'attendance/mine', (l) => l.hubMyAttendance, standalone: true),
  HubEntry('settings', 'settings', (l) => l.hubSettings),
];

/// 學生與成績: everything about the course's students, each page with a line that says what it is for. At every width, so a page
/// is found in the same place on a phone and on a computer; back returns here. The students first, then what they did.
final staffHubSections = [
  (title: (AppLocalizations l) => l.hubGroupStudents, entries: _aboutStudents),
  (title: (AppLocalizations l) => l.hubGroupResults, entries: _aboutResults),
];

final _aboutStudents = [
  HubEntry('roster', 'roster', (l) => l.hubRoster, icon: AppIcons.users, hint: (l) => l.hubRosterHint),
  HubEntry('groups', 'roster/groups', (l) => l.groupsTitle, icon: AppIcons.shuffle, hint: (l) => l.hubGroupsHint, standalone: true),
  HubEntry(
    'attendance',
    'stats/attendance',
    (l) => l.attSummary,
    icon: AppIcons.userCheck,
    hint: (l) => l.hubAttendanceHint,
    standalone: true,
  ),
  HubEntry('alerts', 'stats/alerts', (l) => l.hubAlerts, icon: AppIcons.bell, hint: (l) => l.hubAlertsHint, standalone: true),
];

final _aboutResults = [
  HubEntry('grades', 'stats?view=grades', (l) => l.gradeTab, icon: AppIcons.graduationCap, hint: (l) => l.hubGradesHint),
  HubEntry('stats', 'stats', (l) => l.hubStats, icon: AppIcons.chartColumn, hint: (l) => l.hubStatsHint),
  HubEntry('exports', 'stats/exports', (l) => l.hubExports, icon: AppIcons.download, hint: (l) => l.hubExportsHint, standalone: true),
];

/// Course tabs a student reaches through the hub on a phone (its slot is selected while one of them is open).
const hubBranchPaths = {'hub', 'activities', 'stats', 'roster', 'settings'};

/// Course tabs the staff reach through their list, at every width.
const staffHubPaths = {'roster', 'stats'};

/// A student's records as a handout's table of contents (name, dotted leader, chevron), or the staff's described list. No extra
/// requests.
class CourseHubPage extends ConsumerWidget {
  const CourseHubPage({super.key, required this.courseId});

  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The entries depend on the role: nothing is listed until the course says which one this is.
    return ColoredBox(
      color: context.appColors.paper,
      child: CourseRoleGate(
        courseId: courseId,
        fromCopy: true,
        builder: (role) => URefresh(
          onRefresh: () async {
            try {
              final done = ref.refresh(courseProvider(courseId).future);
              await done;
            } on Object {
              // The frame shows it.
            }
          },
          // All of the page can be pulled, also below a short list.
          child: SizedBox.expand(child: role.isStaff ? _staff(context, ref) : _student(context)),
        ),
      ),
    );
  }

  void _open(BuildContext context, HubEntry e) =>
      e.standalone ? context.push('/courses/$courseId/${e.path}') : context.go('/courses/$courseId/${e.path}');

  Widget _staff(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // The pages above the frame do not ask for the role: from the copy of someone who is a student by now they would open, and stay.
    final known = ref.watch(courseProvider(courseId).select((c) => c.hasValue));
    Widget section(({String Function(AppLocalizations) title, List<HubEntry> entries}) s) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(s.title(l10n), padding: const EdgeInsets.fromLTRB(16, 16, 16, 4)),
        for (final e in s.entries)
          URow(
            key: ValueKey('hub-${e.key}'),
            threeLine: true,
            enabled: known || !e.standalone,
            leading: Icon(e.icon),
            title: e.key == 'roster' ? _InviteReminder(courseId: courseId, child: Text(e.label(l10n))) : Text(e.label(l10n)),
            subtitle: Text(e.hint!(l10n)),
            trailing: const Icon(AppIcons.chevronRight, size: AppIconSize.md),
            onTap: () => _open(context, e),
          ),
      ],
    );
    return SingleChildScrollView(
      key: const ValueKey('course-hub'),
      padding: const EdgeInsets.symmetric(vertical: 8).clearOfBottom(context),
      child: LayoutBuilder(
        builder: (context, box) {
          final sections = [for (final s in staffHubSections) section(s)];
          // Beside each other where both keep a readable width, and no wider: the arrow stays by its words.
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(640)) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sections);
          }
          return Align(
            alignment: AlignmentDirectional.topStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, s) in sections.indexed) ...[if (i > 0) const SizedBox(width: 24), Expanded(child: s)],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _student(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    return ListView(
      key: const ValueKey('course-hub'),
      padding: const EdgeInsets.symmetric(vertical: 16).clearOfBottom(context),
      children: [
        SectionHeading(l10n.tabHubStudent, padding: const EdgeInsets.fromLTRB(20, 0, 20, 12)),
        const RuleDivider(),
        for (final e in studentHubEntries) ...[
          UTappable(
            key: ValueKey('hub-${e.key}'),
            // The inset ground below is the focus cue; the default ring would draw square-ish corners.
            focusRing: false,
            onTap: () => _open(context, e),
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
    body: child,
  );
}
