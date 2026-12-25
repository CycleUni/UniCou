import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show foldersProvider;
import 'question_set_models.dart';
import 'question_sets_repository.dart';

/// Copies questions of a set into the bank of a course the person teaches. Resolves to true once they are there.
/// [pictures]: how many are copied along.
Future<bool> showAddToCourseDialog(BuildContext context, {required String setId, required List<String> itemIds, int pictures = 0}) async =>
    await showUDialog<bool>(
      context: context,
      builder: (_) => _AddToCourseDialog(setId: setId, itemIds: itemIds, pictures: pictures),
    ) ??
    false;

class _AddToCourseDialog extends ConsumerStatefulWidget {
  const _AddToCourseDialog({required this.setId, required this.itemIds, required this.pictures});
  final int pictures;
  final String setId;
  final List<String> itemIds;

  @override
  ConsumerState<_AddToCourseDialog> createState() => _AddToCourseDialogState();
}

class _AddToCourseDialogState extends ConsumerState<_AddToCourseDialog> {
  String? _course;
  String? _folder;
  String _status = 'ready';
  bool _busy = false;
  Object? _error;
  AddToCourseResult? _result;

  /// One key per choice: a tap again after a lost answer never adds the questions twice.
  final _keys = <(String, String?, String), String>{};

  Future<void> _add() async {
    final course = _course!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(questionSetsRepositoryProvider)
          .addToCourse(
            widget.setId,
            courseId: course,
            itemIds: widget.itemIds,
            folderId: _folder,
            status: _status,
            idempotencyKey: _keys[(course, _folder, _status)] ??= const Uuid().v7(),
          );
      if (mounted) setState(() => _result = r);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final courses = ref.watch(staffCoursesProvider);
    final result = _result;
    return result == null ? _form(l10n, courses) : _done(l10n, courses, result);
  }

  Widget _form(AppLocalizations l10n, List<CourseSummary> courses) {
    final course = _course;
    // The chapters of a course are read only once it is chosen.
    final folders = course == null ? null : ref.watch(foldersProvider(course));
    return UDialog(
      scrollable: true,
      title: Text(l10n.qsetAddToCourse),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          USelect<String>(
            key: const ValueKey('qadd-course'),
            label: l10n.qsetCourse,
            required: true,
            value: course,
            options: [
              for (final c in courses) USelectOption(c.id, [c.title, if (c.semester != null) c.semester!].join(' · '), short: c.title),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() {
                    _course = v;
                    _folder = null;
                  }),
          ),
          const SizedBox(height: 16),
          USelect<String>(
            key: const ValueKey('qadd-folder'),
            label: l10n.actFolder,
            value: _folder ?? '',
            options: [
              USelectOption('', l10n.qsetChapterNone),
              for (final f in folders?.value ?? const <Folder>[]) USelectOption(f.id, f.name),
            ],
            helper: folders != null && folders.hasError ? l10n.qsetChapterLoadFailed : null,
            onChanged: _busy || folders?.value == null ? null : (v) => setState(() => _folder = v.isEmpty ? null : v),
          ),
          const SizedBox(height: 16),
          USelect<String>(
            key: const ValueKey('qadd-status'),
            label: l10n.qimpSaveAs,
            value: _status,
            options: [USelectOption('ready', l10n.qimpStatusReady), USelectOption('draft', l10n.qimpStatusDraft)],
            onChanged: _busy ? null : (v) => setState(() => _status = v),
          ),
          if (widget.pictures > 0) ...[
            const SizedBox(height: 12),
            Text(l10n.qsetAddPictures(widget.pictures), key: const ValueKey('qadd-pictures')),
          ],
          if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
          // Too many pictures to copy at once is said of the chosen questions.
          if (ErrorCodeMapper.fieldError(l10n, _error, 'item_ids') case final problem?)
            Text(problem, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('qadd-submit'),
          busy: _busy,
          onPressed: course == null ? null : _add,
          label: Text(l10n.qsetAdd(widget.itemIds.length)),
        ),
      ],
    );
  }

  Widget _done(AppLocalizations l10n, List<CourseSummary> courses, AddToCourseResult r) {
    final title = courses.where((c) => c.id == _course).firstOrNull?.title ?? '';
    return UDialog(
      scrollable: true,
      title: Text(l10n.qsetAddToCourse),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(liveRegion: true, child: Text(l10n.qsetAdded(r.created, title), key: const ValueKey('qadd-done'))),
          if (r.textKeysDropped > 0) ...[
            const SizedBox(height: 12),
            Text(l10n.qsetKeysDropped(r.textKeysDropped), key: const ValueKey('qadd-keys-dropped')),
          ],
        ],
      ),
      actions: [
        UButton.quiet(key: const ValueKey('qadd-close'), onPressed: () => Navigator.of(context).pop(true), label: Text(l10n.close)),
        UButton(
          key: const ValueKey('qadd-open-bank'),
          onPressed: () {
            final router = GoRouter.of(context);
            Navigator.of(context).pop(true);
            router.go(Routes.courseTab(_course!, 'activities'));
          },
          label: Text(l10n.qsetOpenBank),
        ),
      ],
    );
  }
}
