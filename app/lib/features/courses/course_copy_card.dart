import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_validation.dart';
import '../../shared/ui/ui.dart';
import 'course_copy.dart';
import 'course_date_fields.dart';
import 'course_models.dart';

/// Settings card: copy the whole course into a new term (SDD §22.34). Only for the course's primary teacher
/// with a teacher account; anyone else sees nothing. Works on archived courses too.
class CopyCourseCard extends ConsumerWidget {
  const CopyCourseCard({super.key, required this.course});
  final CourseDetail course;

  /// Whether [CopyCourseCard] shows anything (the server refuses everyone else).
  static bool visibleFor(CourseDetail course, AuthState auth) => course.isPrimary && auth is SignedIn && auth.role == GlobalRole.teacher;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final copy = ref.watch(courseCopyProvider(course.id));
    return UCard(
      key: const ValueKey('copy-course-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.courseCopyTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            copy.running
                ? l10n.courseCopyRunning
                : copy.result != null
                ? l10n.courseCopyDone(copy.result!.title)
                : copy.job != null
                ? l10n.courseCopyInterrupted
                : l10n.courseCopyHint,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          UButton.secondary(
            key: const ValueKey('copy-course'),
            icon: AppIcons.copy,
            label: Text(copy.running || copy.job != null || copy.result != null ? l10n.courseCopyView : l10n.courseCopyOpen),
            onPressed: () => showUDialog<void>(
              context: context,
              builder: (_) => _CopyCourseDialog(course: course, router: GoRouter.of(context)),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyCourseDialog extends ConsumerStatefulWidget {
  const _CopyCourseDialog({required this.course, required this.router});
  final CourseDetail course;
  final GoRouter router;

  @override
  ConsumerState<_CopyCourseDialog> createState() => _CopyCourseDialogState();
}

class _CopyCourseDialogState extends ConsumerState<_CopyCourseDialog> {
  late final _title = TextEditingController(text: widget.course.title);

  /// The current term of the course's calendar unless something else is picked.
  final _dates = CourseDatesDraft();
  final _validation = UFormValidation();

  @override
  void dispose() {
    _title.dispose();
    _validation.dispose();
    super.dispose();
  }

  CourseCopyController get _controller => ref.read(courseCopyProvider(widget.course.id).notifier);

  void _start() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    if (!_validation.attempt(_dates.valid)) return setState(() {});
    unawaited(_controller.start(title: title, dates: _dates.dates.toBody()));
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final copy = ref.watch(courseCopyProvider(widget.course.id));
    final result = copy.result;
    final close = UButton.quiet(key: const ValueKey('copy-close'), onPressed: _close, label: Text(l10n.close));
    final Widget content;
    final List<Widget> actions;
    if (result != null) {
      content = _Done(result: result);
      actions = [
        UButton.quiet(
          key: const ValueKey('copy-finish'),
          onPressed: () {
            _controller.reset();
            _close();
          },
          label: Text(l10n.close),
        ),
        UButton(
          key: const ValueKey('copy-go'),
          onPressed: () {
            final router = widget.router;
            _controller.reset();
            _close();
            router.go(Routes.course(result.courseId));
          },
          label: Text(l10n.courseCopyGo),
        ),
      ];
    } else if (copy.running) {
      content = _Progress(copy: copy);
      actions = [close];
    } else if (copy.job != null) {
      content = Column(
        key: const ValueKey('copy-interrupted'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.courseCopyInterrupted),
          const SizedBox(height: 8),
          Text(l10n.courseCopyResumeHint),
          if (copy.error != null) ...[const SizedBox(height: 12), ErrorBanner(error: copy.error)],
        ],
      );
      actions = [
        UButton.quiet(key: const ValueKey('copy-abandon'), onPressed: _controller.reset, label: Text(l10n.courseCopyAbandon)),
        UButton(key: const ValueKey('copy-resume'), onPressed: () => unawaited(_controller.resume()), label: Text(l10n.courseCopyResume)),
      ];
    } else {
      content = _form(l10n, copy.error);
      actions = [
        UButton.quiet(onPressed: _close, label: Text(l10n.cancel)),
        ValueListenableBuilder(
          valueListenable: _title,
          builder: (_, value, _) => UButton(
            key: const ValueKey('copy-start'),
            onPressed: value.text.trim().isEmpty ? null : _start,
            label: Text(l10n.courseCopyStart),
          ),
        ),
      ];
    }
    return UDialog(title: Text(l10n.courseCopyTitle), scrollable: true, content: content, actions: actions);
  }

  Widget _form(AppLocalizations l10n, Object? error) {
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, error, f);
    final crossSchool = error is AppError && error.code == 'courses.errCrossSchool';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UTextField(
          key: const ValueKey('copy-title'),
          controller: _title,
          maxLength: 100,
          label: l10n.courseCopyNewTitle,
          error: err('title'),
        ),
        // The copy keeps the course's calendar (SDD §22.62).
        CourseDateFields(
          key: const ValueKey('copy-dates'),
          draft: _dates,
          onChanged: () => setState(() {}),
          ownRegion: widget.course.region,
          showRegion: false,
          error: error,
          validate: _validation.show,
        ),
        _List(
          icon: AppIcons.check,
          heading: l10n.courseCopyIncludesTitle,
          lines: [l10n.courseCopyIncludesContent, l10n.courseCopyIncludesAssignments, l10n.courseCopyIncludesSettings],
        ),
        const SizedBox(height: 12),
        _List(
          icon: AppIcons.x,
          heading: l10n.courseCopyExcludesTitle,
          lines: [
            l10n.courseCopyExcludesPeople,
            l10n.courseCopyExcludesRecords,
            l10n.courseCopyExcludesSchedule,
            l10n.courseCopyExcludesSeb,
          ],
        ),
        if (crossSchool)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              l10n.courseCopyCrossSchool,
              key: const ValueKey('copy-cross-school'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          )
        else if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ErrorBanner(error: error),
          ),
      ],
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.icon, required this.heading, required this.lines});
  final IconData icon;
  final String heading;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(heading, style: Theme.of(context).textTheme.titleSmall),
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 3), child: Icon(icon, size: 16)),
              const SizedBox(width: 8),
              Expanded(child: Text(line)),
            ],
          ),
        ),
    ],
  );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.copy});
  final CourseCopyState copy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final total = copy.filesTotal;
    final text = total == 0 ? l10n.courseCopyRunning : l10n.courseCopyFiles(copy.filesDone, total);
    return Column(
      key: const ValueKey('copy-progress'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: Text(text)),
        const SizedBox(height: 8),
        UProgressBar(value: total == 0 ? null : copy.filesDone / total, height: 8, semanticLabel: text),
        const SizedBox(height: 12),
        Text(l10n.courseCopyRunningHint, style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}

class _Done extends StatelessWidget {
  const _Done({required this.result});
  final CourseCopyResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget warning(String key, String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        key: ValueKey(key),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(AppIcons.circleAlert, size: 18, color: context.appColors.caution),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return Column(
      key: const ValueKey('copy-done'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Text(l10n.courseCopyDone(result.title))),
        const SizedBox(height: 8),
        Text(l10n.courseCopyCounts(result.folders, result.activities, result.assignments, result.files)),
        const SizedBox(height: 8),
        Text(l10n.courseCopyNext),
        if (result.sebNotCopied > 0) warning('copy-warn-seb', l10n.courseCopySebWarning(result.sebNotCopied)),
        if (result.filesMissing > 0) warning('copy-warn-files', l10n.courseCopyFilesMissing(result.filesMissing)),
      ],
    );
  }
}
