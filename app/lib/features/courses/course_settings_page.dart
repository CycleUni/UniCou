import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/two_columns.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../deleted/deleted_repository.dart';
import '../onboarding/data_badge.dart';
import 'course_archive.dart';
import 'course_copy_card.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'course_periods_card.dart';
import 'course_settings_extras.dart';
import 'courses_repository.dart';
import 'folders_panel.dart';
import 'join_code_card.dart';
import 'meetings_editor.dart';

/// Course settings tab (staff; a student sees the details and "leave the course"): details (T-CRS-02), period table and meeting times (timetable, SDD §22.10), join code (T-CRS-03), chapters (M1-F05), student
/// access switches (T-CRS-06, T-CRS-08), copying questions in (T-CRS-07), copying the whole course to a new term (§22.34), archiving / restoring and deleting the course (T-CRS-05).
class CourseSettingsPage extends ConsumerWidget {
  const CourseSettingsPage({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(courseProvider(courseId));
    // Another teacher changed the title, meetings, periods or join code (docs/02-SDD.md 9.4.6): the course is read once. A form being
    // edited keeps its rows (see the meeting times card) and shows a notice instead.
    listenCourseChanged(
      ref,
      courseId,
      'settings',
      () => ref.invalidate(courseProvider(courseId)),
      ledger: ref.watch(hintLedgerProvider((courseId, 'course'))),
    );
    final auth = ref.watch(authStateProvider);
    return AsyncView(
      value: course,
      loading: const SkeletonList(count: 2),
      onRetry: () => ref.invalidate(courseProvider(courseId)),
      describeError: ErrorCodeMapper.describe,
      data: (c) {
        // A student has no settings to change: the course's details and the way out.
        if (c.role == CourseRole.student) {
          return PageInsets(
            width: PageWidth.detail,
            padding: const EdgeInsets.all(16).clearOfBottom(context),
            builder: (context, padding) => ListView(
              key: const ValueKey('student-settings'),
              padding: padding,
              children: [
                _CourseInfoCard(course: c, editable: false),
                const SizedBox(height: 16),
                const DataBadge(),
              ],
            ),
          );
        }
        // Archived: read-only, so restoring comes first (full width above both columns).
        final restore = c.isArchived ? ArchiveCourseCard(course: c) : null;
        final details = [_CourseInfoCard(course: c), CoursePeriodsCard(course: c), MeetingTimesCard(course: c), JoinCodeCard(course: c)];
        final manage = [
          FoldersPanel(courseId: courseId),
          StudentAccessCard(course: c),
          CopyActivitiesCard(courseId: courseId),
          if (!c.isArchived && ref.watch(restoreOfferedProvider))
            UCard(
              child: UListRow(
                key: const ValueKey('recently-deleted'),
                leading: const Icon(AppIcons.history),
                title: Text(AppLocalizations.of(context).deletedTitle),
                trailing: const Icon(AppIcons.chevronRight),
                onTap: () => context.push('/courses/$courseId/settings/deleted'),
              ),
            ),
          if (CopyCourseCard.visibleFor(c, auth)) CopyCourseCard(course: c),
          if (!c.isArchived) ArchiveCourseCard(course: c),
          DeleteCourseCard(course: c),
        ];
        return ListView(
          padding: const EdgeInsets.all(16).clearOfBottom(context),
          children: [
            if (restore != null) ...[restore, const SizedBox(height: 16)],
            // Wide windows: details on the left, what the course does and the dangerous ones on the right.
            TwoColumns(
              key: ValueKey('settings-columns-${c.id}'),
              name: 'settings',
              two: WindowSize.of(context).showsTwoPanes,
              gap: 16,
              stackedGap: 16,
              first: _Stack(details),
              second: _Stack(manage),
            ),
            const SizedBox(height: 16),
            const DataBadge(),
          ],
        );
      },
    );
  }
}

/// Cards one under the other with the page's 16 px gap.
class _Stack extends StatelessWidget {
  const _Stack(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 16), children[i]],
    ],
  );
}

class _CourseInfoCard extends ConsumerWidget {
  const _CourseInfoCard({required this.course, this.editable = true});
  final CourseDetail course;

  /// A teacher edits the course here; a student, who has nothing to edit, leaves it.
  final bool editable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UHeadedCard(
      title: l10n.courseInfo,
      actions: [
        if (editable)
          UButton.quiet(
            key: const ValueKey('edit-course'),
            icon: AppIcons.pencil,
            label: Text(l10n.courseEdit),
            onPressed: () async {
              final container = ProviderScope.containerOf(context, listen: false);
              final api = container.read(apiClientProvider);
              final writes = api.writes;
              await showCourseFormDialog(context, existing: course);
              // Cancelled: nothing was sent, nothing to read.
              if (api.writes == writes) return;
              // Saved or conflicted: either way show the server's current version.
              container
                ..invalidate(courseProvider(course.id))
                ..invalidate(coursesProvider);
            },
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(course.title, style: theme.textTheme.titleLarge),
          if (course.dates.text(l10n) case final dates?)
            Text(dates, key: const ValueKey('course-dates'), style: theme.textTheme.bodyMedium),
          if (course.description != null && course.description!.isNotEmpty) ...[const SizedBox(height: 8), Text(course.description!)],
          if (!editable) ...[const SizedBox(height: 16), LeaveCourseButton(course: course)],
        ],
      ),
    );
  }
}
