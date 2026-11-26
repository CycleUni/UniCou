import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_archive.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'course_periods_card.dart';
import 'course_settings_extras.dart';
import 'courses_repository.dart';
import 'folders_panel.dart';
import 'meetings_editor.dart';

/// Staff-only course settings tab: details (T-CRS-02), period table and meeting times (timetable, SDD §22.10), join code (T-CRS-03), chapters (M1-F05), student
/// access switches (T-CRS-06, T-CRS-08), copying questions in (T-CRS-07), archiving / restoring and deleting the course (T-CRS-05).
class CourseSettingsPage extends ConsumerWidget {
  const CourseSettingsPage({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(courseProvider(courseId));
    return AsyncView(
      value: course,
      loading: const SkeletonList(count: 2),
      onRetry: () => ref.invalidate(courseProvider(courseId)),
      describeError: ErrorCodeMapper.describe,
      data: (c) {
        // Archived: read-only, so restoring comes first (full width above both columns).
        final restore = c.isArchived ? ArchiveCourseCard(course: c) : null;
        final details = [_CourseInfoCard(course: c), CoursePeriodsCard(course: c), MeetingTimesCard(course: c), _JoinCodeCard(course: c)];
        final manage = [
          FoldersPanel(courseId: courseId),
          StudentAccessCard(course: c),
          CopyActivitiesCard(courseId: courseId),
          if (!c.isArchived) ArchiveCourseCard(course: c),
          DeleteCourseCard(course: c),
        ];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (restore != null) ...[restore, const SizedBox(height: 12)],
            if (WindowSize.of(context).showsTwoPanes)
              // Wide windows: details on the left, what the course does and the dangerous ones on the right.
              Row(
                key: const ValueKey('settings-two-columns'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Stack(details)),
                  const SizedBox(width: 16),
                  Expanded(child: _Stack(manage)),
                ],
              )
            else
              _Stack([...details, ...manage]),
          ],
        );
      },
    );
  }
}

/// Cards one under the other with the page's 12 px gap.
class _Stack extends StatelessWidget {
  const _Stack(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 12), children[i]],
    ],
  );
}

class _CourseInfoCard extends ConsumerWidget {
  const _CourseInfoCard({required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(l10n.courseInfo, style: theme.textTheme.titleMedium)),
                TextButton.icon(
                  key: const ValueKey('edit-course'),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(l10n.courseEdit),
                  onPressed: () async {
                    await showCourseFormDialog(context, existing: course);
                    // Saved or conflicted: either way show the server's current version.
                    ref
                      ..invalidate(courseProvider(course.id))
                      ..invalidate(coursesProvider);
                  },
                ),
              ],
            ),
            Text(course.title, style: theme.textTheme.titleLarge),
            if (course.semester != null && course.semester!.isNotEmpty) Text(course.semester!, style: theme.textTheme.bodyMedium),
            if (course.description != null && course.description!.isNotEmpty) ...[const SizedBox(height: 8), Text(course.description!)],
          ],
        ),
      ),
    );
  }
}

class _JoinCodeCard extends ConsumerStatefulWidget {
  const _JoinCodeCard({required this.course});
  final CourseDetail course;

  @override
  ConsumerState<_JoinCodeCard> createState() => _JoinCodeCardState();
}

class _JoinCodeCardState extends ConsumerState<_JoinCodeCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(courseProvider(widget.course.id));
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
    final repo = ref.read(coursesRepositoryProvider);
    final c = widget.course;
    final code = c.joinCodeEnabled ? c.joinCode : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.courseJoinCode, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (code != null)
              Row(
                children: [
                  SelectableText(
                    code,
                    key: const ValueKey('join-code-value'),
                    style: theme.textTheme.displaySmall?.copyWith(letterSpacing: 8),
                  ),
                  IconButton(
                    tooltip: l10n.copy,
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.copied)));
                    },
                  ),
                ],
              )
            else
              Text(l10n.joinCodeDisabled, key: const ValueKey('join-code-disabled')),
            const SizedBox(height: 8),
            Text(l10n.joinCodeHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  key: const ValueKey('reset-join-code'),
                  onPressed: _busy
                      ? null
                      : () async {
                          if (code != null && !await confirm(context, title: l10n.joinCodeReset, message: l10n.joinCodeResetConfirm)) {
                            return;
                          }
                          await _run(() => repo.resetJoinCode(c.id));
                        },
                  child: Text(code == null ? l10n.joinCodeEnable : l10n.joinCodeReset),
                ),
                if (code != null)
                  TextButton(
                    key: const ValueKey('disable-join-code'),
                    onPressed: _busy ? null : () => _run(() => repo.disableJoinCode(c.id)),
                    child: Text(l10n.joinCodeDisable),
                  ),
              ],
            ),
            ErrorBanner(error: _error),
          ],
        ),
      ),
    );
  }
}
