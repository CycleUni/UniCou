import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../home/home_repository.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Archiving moves a course between the lists, Home and the timetable: reload them all.
void invalidateCourseArchive(WidgetRef ref, String cid) => ref
  ..invalidate(courseProvider(cid))
  ..invalidate(coursesProvider)
  ..invalidate(archivedCoursesProvider)
  ..invalidate(homeProvider);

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
  final messenger = ScaffoldMessenger.of(context);
  context.go(Routes.courses);
  invalidateCourseArchive(ref, course.id);
  messenger.showSnackBar(SnackBar(content: Text(l10n.courseArchived)));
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
  final messenger = ScaffoldMessenger.of(context);
  invalidateCourseArchive(ref, course.id);
  // The socket stopped for good when the course was archived (close 4010).
  ref.invalidate(liveProvider(course.id));
  messenger.showSnackBar(SnackBar(content: Text(l10n.courseUnarchived)));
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
    return Card(
      key: const ValueKey('archive-course-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(archived ? l10n.courseUnarchive : l10n.courseArchive, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              !owner ? l10n.courseArchiveOwnerOnly : (archived ? l10n.courseUnarchiveHint : l10n.courseArchiveHint),
              style: theme.textTheme.bodySmall,
            ),
            if (owner) ...[
              const SizedBox(height: 8),
              if (archived)
                FilledButton.icon(
                  key: const ValueKey('unarchive-course'),
                  icon: const Icon(Icons.unarchive_outlined),
                  label: Text(l10n.courseUnarchive),
                  onPressed: _busy ? null : () => _run(unarchiveCourse),
                )
              else
                OutlinedButton.icon(
                  key: const ValueKey('archive-course'),
                  icon: const Icon(Icons.archive_outlined),
                  label: Text(l10n.courseArchive),
                  onPressed: _busy ? null : () => _run(archiveCourse),
                ),
            ],
            ErrorBanner(error: _error),
          ],
        ),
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final owner = widget.course.role == CourseRole.owner;
    return MaterialBanner(
      key: const ValueKey('archived-banner'),
      backgroundColor: scheme.secondaryContainer,
      leading: Icon(Icons.archive_outlined, color: scheme.onSecondaryContainer),
      content: Text(l10n.courseArchivedBanner, style: TextStyle(color: scheme.onSecondaryContainer)),
      actions: [
        if (owner)
          TextButton(key: const ValueKey('banner-unarchive'), onPressed: _busy ? null : _restore, child: Text(l10n.courseUnarchive))
        else
          const SizedBox.shrink(),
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
  await ref.read(coursesRepositoryProvider).leave(course.id);
  if (!context.mounted) return true;
  final messenger = ScaffoldMessenger.of(context);
  context.go(Routes.courses);
  invalidateCourseArchive(ref, course.id);
  messenger.showSnackBar(SnackBar(content: Text(l10n.courseLeft)));
  return true;
}

/// Student's course menu in the app bar: 退出課程.
class LeaveCourseMenu extends ConsumerWidget {
  const LeaveCourseMenu({super.key, required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<String>(
      key: const ValueKey('course-menu'),
      tooltip: l10n.courseMenu,
      onSelected: (_) async {
        try {
          await leaveCourse(context, ref, course);
        } on Object catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
          }
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          key: const ValueKey('leave-course'),
          value: 'leave',
          child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.logout), title: Text(l10n.courseLeave)),
        ),
      ],
    );
  }
}
