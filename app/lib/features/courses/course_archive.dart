import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../home/home_repository.dart';
import 'course_banner.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Archiving moves a course between the lists, Home and the timetable: reload them all.
void invalidateCourseArchive(void Function(ProviderOrFamily) invalidate, String cid) {
  invalidate(courseProvider(cid));
  invalidate(coursesProvider);
  invalidate(archivedCoursesProvider);
  invalidate(homeProvider);
}

/// Owner: confirm, `POST /courses/{cid}/archive`, back to the course list. Returns whether it was archived.
Future<bool> archiveCourse(BuildContext context, WidgetRef ref, CourseDetail course) async {
  final l10n = AppLocalizations.of(context);
  final ok = await confirm(
    context,
    title: l10n.courseArchiveConfirmTitle(course.title),
    message: l10n.courseArchiveConfirm,
    confirmLabel: l10n.courseArchive,
  );
  if (!ok || !context.mounted) return false;
  await ref.read(coursesRepositoryProvider).archive(course.id);
  if (!context.mounted) return true;
  final toast = UToaster.of(context);
  context.go(Routes.courses);
  invalidateCourseArchive(ref.invalidate, course.id);
  toast.show(l10n.courseArchived);
  return true;
}

/// Owner: confirm, `POST /courses/{cid}/unarchive`, stay in the course (the live channel starts again).
Future<bool> unarchiveCourse(BuildContext context, WidgetRef ref, CourseDetail course) async {
  final l10n = AppLocalizations.of(context);
  final ok = await confirm(
    context,
    title: l10n.courseUnarchiveConfirmTitle(course.title),
    message: l10n.courseUnarchiveConfirm,
    confirmLabel: l10n.courseUnarchive,
  );
  if (!ok || !context.mounted) return false;
  await ref.read(coursesRepositoryProvider).unarchive(course.id);
  if (!context.mounted) return true;
  final toast = UToaster.of(context);
  invalidateCourseArchive(ref.invalidate, course.id);
  // The socket stopped for good when the course was archived (close 4010).
  ref.invalidate(liveProvider(course.id));
  toast.show(l10n.courseUnarchived);
  return true;
}

/// Settings card next to the delete danger zone: archive an active course or restore an archived one (owner).
class ArchiveCourseCard extends ConsumerStatefulWidget {
  const ArchiveCourseCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<ArchiveCourseCard> createState() => _ArchiveCourseCardState();
}

class _ArchiveCourseCardState extends ConsumerState<ArchiveCourseCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<bool> Function(BuildContext, WidgetRef, CourseDetail) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(context, ref, widget.course);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = widget.course;
    final owner = c.role == CourseRole.owner;
    final archived = c.isArchived;
    return UCard(
      key: const ValueKey('archive-course-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(archived ? l10n.courseUnarchive : l10n.courseArchive, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            !owner ? l10n.courseArchiveOwnerOnly : (archived ? l10n.courseUnarchiveHint : l10n.courseArchiveHint),
            style: theme.textTheme.bodyMedium,
          ),
          if (owner) ...[
            const SizedBox(height: 8),
            if (archived)
              UButton(
                key: const ValueKey('unarchive-course'),
                icon: AppIcons.archiveRestore,
                label: Text(l10n.courseUnarchive),
                onPressed: _busy ? null : () => _run(unarchiveCourse),
              )
            else
              UButton.secondary(
                key: const ValueKey('archive-course'),
                icon: AppIcons.archive,
                label: Text(l10n.courseArchive),
                onPressed: _busy ? null : () => _run(archiveCourse),
              ),
          ],
          ErrorBanner(error: _error),
        ],
      ),
    );
  }
}

/// Top of an archived course, for everyone: read-only notice, plus restore for the owner.
class ArchivedCourseBanner extends ConsumerStatefulWidget {
  const ArchivedCourseBanner({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<ArchivedCourseBanner> createState() => _ArchivedCourseBannerState();
}

class _ArchivedCourseBannerState extends ConsumerState<ArchivedCourseBanner> {
  bool _busy = false;

  Future<void> _restore() async {
    setState(() => _busy = true);
    try {
      await unarchiveCourse(context, ref, widget.course);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final owner = widget.course.role == CourseRole.owner;
    return CourseBanner(
      key: const ValueKey('archived-banner'),
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
      icon: AppIcons.archive,
      message: Text(l10n.courseArchivedBanner),
      actions: [
        if (owner)
          UButton.quiet(key: const ValueKey('banner-unarchive'), onPressed: _busy ? null : _restore, label: Text(l10n.courseUnarchive)),
      ],
    );
  }
}

/// Student: confirm, `POST /courses/{cid}/leave`, back to the course list (works on archived courses too).
Future<bool> leaveCourse(BuildContext context, WidgetRef ref, CourseDetail course) async {
  final l10n = AppLocalizations.of(context);
  final ok = await confirm(
    context,
    title: l10n.courseLeaveConfirmTitle(course.title),
    message: l10n.courseLeaveConfirm,
    confirmLabel: l10n.courseLeave,
    destructive: true,
  );
  if (!ok || !context.mounted) return false;
  // Taken now: the server closes the course to this student at once, and its page can be gone before the answer comes.
  final router = GoRouter.of(context);
  final toast = UToaster.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  await container.read(coursesRepositoryProvider).leave(course.id);
  router.go(Routes.courses);
  invalidateCourseArchive(container.invalidate, course.id);
  toast.show(l10n.courseLeft);
  return true;
}

/// Student's course settings: leaving the course, the one thing a student can change here. A danger button
/// of its own (one action, so no menu); the confirmation says what leaving does.
class LeaveCourseCard extends ConsumerWidget {
  const LeaveCourseCard({super.key, required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return UCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UButton(
            key: const ValueKey('leave-course'),
            variant: UButtonVariant.danger,
            icon: AppIcons.logOut,
            label: Text(l10n.courseLeave),
            onPressed: () async {
              try {
                await leaveCourse(context, ref, course);
              } on Object catch (e) {
                if (context.mounted) showToast(context, ErrorCodeMapper.describe(context, e));
              }
            },
          ),
        ],
      ),
    );
  }
}
