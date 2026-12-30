import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Bumped after questions are copied in, so open question lists reload (T-CRS-07).
class ActivitiesCopiedNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final activitiesCopiedProvider = NotifierProvider<ActivitiesCopiedNotifier, int>(ActivitiesCopiedNotifier.new);

/// T-CRS-06 visibility and T-CRS-08 student history (D-19). Staff (owner or TA) may switch both.
class StudentAccessCard extends ConsumerStatefulWidget {
  const StudentAccessCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<StudentAccessCard> createState() => _StudentAccessCardState();
}

class _StudentAccessCardState extends ConsumerState<StudentAccessCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _set({bool? visible, bool? history}) async {
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    final c = widget.course;
    try {
      await ref
          .read(coursesRepositoryProvider)
          .updateSwitches(c.id, rev: c.rev, visibleToStudents: visible, studentHistoryEnabled: history);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      // Saved or conflicted (409): show the server's current state and rev either way.
      container
        ..invalidate(courseProvider(c.id))
        ..invalidate(coursesProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = widget.course;
    return UCard(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.courseStudentAccess, style: Theme.of(context).textTheme.titleMedium),
          ),
          USwitchRow(
            key: const ValueKey('visible-to-students'),
            value: c.visibleToStudents,
            title: Text(l10n.courseVisibleToStudents),
            subtitle: Text(l10n.courseVisibleToStudentsHint),
            onChanged: _busy ? null : (v) => _set(visible: v),
          ),
          USwitchRow(
            key: const ValueKey('student-history'),
            value: c.studentHistoryEnabled,
            title: Text(l10n.courseHistoryEnabled),
            subtitle: Text(l10n.courseHistoryEnabledHint),
            onChanged: _busy ? null : (v) => _set(history: v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ErrorBanner(error: _error),
          ),
        ],
      ),
    );
  }
}

/// T-CRS-07 entry: copy questions from a course the user teaches into this one.
class CopyActivitiesCard extends ConsumerWidget {
  const CopyActivitiesCard({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return UCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.copyActivities, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(l10n.copyActivitiesHint, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 8),
          UButton.secondary(
            key: const ValueKey('copy-activities'),
            icon: AppIcons.copy,
            label: Text(l10n.copyActivities),
            onPressed: () async {
              final toast = UToaster.of(context);
              final n = await showUDialog<int>(
                context: context,
                builder: (_) => CopyActivitiesDialog(courseId: courseId),
              );
              if (n == null || n == 0 || !context.mounted) return;
              ref.read(activitiesCopiedProvider.notifier).bump();
              toast.show(l10n.copyDone(n));
            },
          ),
        ],
      ),
    );
  }
}

/// Pick a source course, tick up to [maxCopy] of its questions, optionally a target chapter. Pops the
/// number of copies made.
class CopyActivitiesDialog extends ConsumerStatefulWidget {
  const CopyActivitiesDialog({super.key, required this.courseId});
  final String courseId;

  /// COPY_ACTIVITIES_MAX on the server (SDD §22.31).
  static const maxCopy = 100;

  @override
  ConsumerState<CopyActivitiesDialog> createState() => _CopyActivitiesDialogState();
}

class _CopyActivitiesDialogState extends ConsumerState<CopyActivitiesDialog> {
  String? _source;
  List<Activity>? _activities;
  bool _loading = false;
  final Set<String> _picked = {};
  String? _folder;
  bool _busy = false;
  Object? _error;

  Future<void> _pickSource(String? cid) async {
    setState(() {
      _source = cid;
      _activities = null;
      _picked.clear();
      _error = null;
      _loading = cid != null;
    });
    if (cid == null) return;
    try {
      final repo = ref.read(activitiesRepositoryProvider);
      final all = <Activity>[];
      String? cursor;
      do {
        final page = await repo.list(cid, cursor: cursor);
        all.addAll(page.items);
        cursor = page.nextCursor;
      } while (cursor != null);
      if (mounted && _source == cid) setState(() => _activities = all);
    } on Object catch (e) {
      if (mounted && _source == cid) setState(() => _error = e);
    } finally {
      if (mounted && _source == cid) setState(() => _loading = false);
    }
  }

  Future<void> _copy() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order = [
        for (final a in _activities!)
          if (_picked.contains(a.id)) a.id,
      ];
      final ids = await ref
          .read(coursesRepositoryProvider)
          .copyActivities(widget.courseId, sourceCourseId: _source!, activityIds: order, folderId: _folder);
      if (mounted) Navigator.of(context).pop(ids.length);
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
    // Same school, staff there, archived ones too (SDD §22.31).
    final courses = ref.watch(questionSourcesProvider(widget.courseId)).value ?? const <QuestionSource>[];
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const <Folder>[];
    final full = _picked.length >= CopyActivitiesDialog.maxCopy;
    final fieldError = ErrorCodeMapper.fieldError(l10n, _error, 'activity_ids') ?? ErrorCodeMapper.fieldError(l10n, _error, 'folder_id');
    final acts = _activities;
    return UDialog(
      title: Text(l10n.copyActivities),
      content: SizedBox(
        width: 520,
        height: (MediaQuery.sizeOf(context).height * 0.6).clamp(240, 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: UHeadBody(
                head: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    USelect<String>(
                      key: const ValueKey('copy-source'),
                      value: _source,
                      label: l10n.copySourceCourse,
                      options: [
                        for (final c in courses)
                          USelectOption(
                            c.id,
                            [
                              c.title,
                              if (c.semester != null && c.semester!.isNotEmpty) c.semester!,
                              if (c.archived) l10n.pickSourceArchived,
                            ].join(' · '),
                          ),
                      ],
                      onChanged: _busy ? null : _pickSource,
                    ),
                    const SizedBox(height: 8),
                    USelect<String?>(
                      key: const ValueKey('copy-folder'),
                      value: _folder,
                      label: l10n.copyTargetFolder,
                      options: [USelectOption(null, l10n.copyNoFolder), for (final f in folders) USelectOption(f.id, f.name)],
                      onChanged: _busy ? null : (v) => setState(() => _folder = v),
                    ),
                    const SizedBox(height: 8),
                    if (acts != null)
                      Text(l10n.copySelected(_picked.length, CopyActivitiesDialog.maxCopy), style: theme.textTheme.bodySmall),
                  ],
                ),
                slivers: [
                  _loading
                      ? const UFillSliver(child: Center(child: USpinner()))
                      : acts == null
                      ? const SliverToBoxAdapter()
                      : acts.isEmpty
                      ? UFillSliver(
                          child: Center(child: Text(l10n.copyNoActivities, key: const ValueKey('copy-empty'))),
                        )
                      : SliverList.builder(
                          itemCount: acts.length,
                          itemBuilder: (context, i) {
                            final a = acts[i];
                            final on = _picked.contains(a.id);
                            return UCheckRow(
                              key: ValueKey('copy-pick-${a.id}'),
                              value: on,
                              title: Row(
                                children: [
                                  Icon(actTypeIcon(a.itemType), size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                              subtitle: Text(actTypeLabel(l10n, a.itemType)),
                              onChanged: _busy || (!on && full)
                                  ? null
                                  : (v) => setState(() => v ? _picked.add(a.id) : _picked.remove(a.id)),
                            );
                          },
                        ),
                ],
              ),
            ),
            if (fieldError != null) Text(fieldError, style: TextStyle(color: theme.colorScheme.error)),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(
          key: const ValueKey('copy-submit'),
          label: l10n.copyAction(_picked.length),
          busy: _busy,
          onPressed: _picked.isEmpty ? null : _copy,
        ),
      ],
    );
  }
}

/// T-CRS-05: owner only. The course name must be typed to arm the button; the server also wants a
/// sign-in from the last 15 minutes, otherwise the user is offered to sign in again.
class DeleteCourseCard extends ConsumerStatefulWidget {
  const DeleteCourseCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<DeleteCourseCard> createState() => _DeleteCourseCardState();
}

class _DeleteCourseCardState extends ConsumerState<DeleteCourseCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _delete() async {
    final c = widget.course;
    final ok = await showUDialog<bool>(
      context: context,
      builder: (_) => _DeleteCourseDialog(title: c.title),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(coursesRepositoryProvider).delete(c.id);
      if (!mounted) return;
      final toast = UToaster.of(context);
      final l10n = AppLocalizations.of(context);
      context.go(Routes.courses);
      ref.invalidate(coursesProvider);
      toast.show(l10n.courseDeleted);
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
    // SDD §22.14: co-teachers manage everything else; deleting stays with the primary teacher.
    final owner = widget.course.role == CourseRole.owner && widget.course.isPrimary;
    return UCard(
      key: const ValueKey('delete-course-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.courseDelete, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.error)),
          const SizedBox(height: 4),
          Text(owner ? l10n.courseDeleteHint : l10n.courseDeleteOwnerOnly, style: theme.textTheme.bodyMedium),
          if (owner) ...[
            const SizedBox(height: 8),
            UButton.danger(
              key: const ValueKey('delete-course'),
              icon: AppIcons.trash2,
              label: Text(l10n.courseDelete),
              onPressed: _busy ? null : _delete,
            ),
          ],
          ErrorBanner(error: _error),
        ],
      ),
    );
  }
}

class _DeleteCourseDialog extends StatefulWidget {
  const _DeleteCourseDialog({required this.title});
  final String title;

  @override
  State<_DeleteCourseDialog> createState() => _DeleteCourseDialogState();
}

class _DeleteCourseDialogState extends State<_DeleteCourseDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final armed = _typed.text.trim() == widget.title.trim();
    return UDialog(
      title: Text(l10n.courseDeleteConfirmTitle(widget.title)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.courseDeleteHint),
            const SizedBox(height: 12),
            UTextField(
              key: const ValueKey('delete-course-name'),
              controller: _typed,
              autofocus: true,
              label: l10n.courseDeleteTypeName,
              hint: widget.title,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton.danger(
          key: const ValueKey('delete-course-confirm'),
          onPressed: armed ? () => Navigator.of(context).pop(true) : null,
          label: Text(l10n.delete),
        ),
      ],
    );
  }
}
