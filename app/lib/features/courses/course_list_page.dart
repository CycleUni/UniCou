import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel;
import '../timetable/course_colors.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart' show meetingPeriods;

String courseRoleLabel(AppLocalizations l10n, CourseRole r) => switch (r) {
  CourseRole.owner => l10n.courseRoleOwner,
  CourseRole.ta => l10n.courseRoleTa,
  CourseRole.student => l10n.courseRoleStudent,
};

/// S-CRS-02 / T-CRS-01: my courses as a card grid on every size (more columns as the window widens).
class CourseListPage extends ConsumerWidget {
  const CourseListPage({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final created = await showCourseFormDialog(context);
    if (created == null || !context.mounted) return;
    ref.invalidate(coursesProvider);
    context.go(Routes.course(created.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final user = me is SignedIn ? me : null;
    final canCreate = user?.canCreateCourses ?? false;
    final canJoin = user?.canJoinCourses ?? false;
    final courses = ref.watch(coursesProvider);
    final Widget? fab = canCreate
        ? FloatingActionButton.extended(
            key: const ValueKey('create-course'),
            onPressed: () => _create(context, ref),
            icon: const Icon(Icons.add),
            label: Text(l10n.courseCreate),
          )
        : canJoin
        ? FloatingActionButton.extended(
            key: const ValueKey('join-course'),
            onPressed: () => context.go(Routes.joinCourse),
            icon: const Icon(Icons.vpn_key_outlined),
            label: Text(l10n.courseJoin),
          )
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.coursesTitle),
        actions: [
          IconButton(
            key: const ValueKey('go-archived'),
            tooltip: l10n.archivedCoursesTitle,
            icon: const Icon(Icons.archive_outlined),
            onPressed: () => context.go(Routes.archivedCourses),
          ),
          if (user?.role == GlobalRole.admin)
            IconButton(
              key: const ValueKey('go-admin'),
              tooltip: l10n.adminTitle,
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () => context.go(Routes.adminUsers),
            ),
        ],
      ),
      floatingActionButton: fab,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(coursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(
            key: const ValueKey('courses-empty'),
            icon: Icons.school_outlined,
            message: canCreate ? l10n.coursesEmptyTeacher : (canJoin ? l10n.coursesEmptyStudent : l10n.coursesEmptyOther),
            action: canCreate
                ? FilledButton(onPressed: () => _create(context, ref), child: Text(l10n.courseCreateFirst))
                : canJoin
                ? FilledButton(onPressed: () => context.go(Routes.joinCourse), child: Text(l10n.courseJoin))
                : null,
          ),
          data: (list) => CourseCardGrid(courses: list),
        ),
      ),
    );
  }
}

/// 週二 第3–4節 · 週四 第2節 (no times: the card is short), or null without meetings.
String? courseMeetingsLine(AppLocalizations l, List<CourseMeeting> meetings) {
  if (meetings.isEmpty) return null;
  return meetings.map((m) => '${l.weekdayFull(weekdayLabel(l, m.weekday))} ${meetingPeriods(l, m)}').join(' · ');
}

/// Responsive grid of [CourseCard]s: one column on phones, more as the window widens.
class CourseCardGrid extends StatelessWidget {
  const CourseCardGrid({super.key = const ValueKey('course-cards'), required this.courses, this.archived = false});
  final List<CourseSummary> courses;

  /// Archived list: muted bands and the archive date instead of meeting times.
  final bool archived;

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context) == WindowSize.compact;
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(compact ? 16 : 24, 16, compact ? 16 : 24, 96),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 360,
        // Phones: one full-width card per row, so less height is needed.
        mainAxisExtent: compact ? 148 : 176,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
      ),
      itemCount: courses.length,
      itemBuilder: (context, i) =>
          CourseCard(key: ValueKey(archived ? 'archived-${courses[i].id}' : 'course-card-${courses[i].id}'), course: courses[i]),
    );
  }
}

/// One course: a band in the course's colour (same as its timetable blocks) with the role, then the title,
/// semester and meeting times.
class CourseCard extends StatelessWidget {
  const CourseCard({super.key, required this.course});
  final CourseSummary course;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = courseScheme(context, course.id);
    final c = course;
    final meetings = courseMeetingsLine(l10n, c.meetings);
    final initial = c.title.trim().isEmpty ? '?' : c.title.trim().characters.first.toUpperCase();
    final archived = c.isArchived;
    final bandColors = archived
        ? [colors.surfaceContainerHighest, colors.surfaceContainerHigh]
        : [colors.primaryContainer, colors.tertiaryContainer];
    final footIcon = archived ? Icons.archive_outlined : (meetings == null ? Icons.event_busy_outlined : Icons.schedule_outlined);
    final footText = archived
        ? l10n.courseArchivedOn(DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(c.archivedAt!)))
        : (meetings ?? l10n.courseNoMeetings);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(Routes.course(c.id)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: bandColors),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: archived ? colors.outline : colors.primary,
                    foregroundColor: colors.onPrimary,
                    child: Text(
                      initial,
                      style: theme.textTheme.titleSmall?.copyWith(color: colors.onPrimary, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Spacer(),
                  if (!c.visibleToStudents) ...[
                    _BandTag(icon: Icons.visibility_off_outlined, label: l10n.courseHiddenFromStudents, colors: colors),
                    const SizedBox(width: 6),
                  ],
                  _BandTag(label: courseRoleLabel(l10n, c.role), colors: colors),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
                    ),
                    if (c.semester != null && c.semester!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(c.semester!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                    const Spacer(),
                    Row(
                      children: [
                        Icon(footIcon, size: 16, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            footText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small pill on a card's colour band (role, hidden from students).
class _BandTag extends StatelessWidget {
  const _BandTag({required this.label, required this.colors, this.icon});
  final String label;
  final ColorScheme colors;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurface);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: colors.surface.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: colors.onSurface), const SizedBox(width: 4)],
          Text(label, style: style),
        ],
      ),
    );
  }
}
