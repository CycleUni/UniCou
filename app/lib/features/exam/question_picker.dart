import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'exam_models.dart' show formatScore;

/// T-EXAM-08 add questions from another course (SDD §22.31): pick a source course (staff there, same school; archived
/// ones too) → filter by chapter or text → open a question to preview and tick its items → add. Pops the
/// picked items as editor input — a snapshot whose pictures the server already copied into [courseId]; the
/// exam keeps them only once it is saved. At most [room] items (what the exam still holds).
class QuestionPickerDialog extends ConsumerStatefulWidget {
  const QuestionPickerDialog({super.key, required this.courseId, required this.room});
  final String courseId;
  final int room;

  @override
  ConsumerState<QuestionPickerDialog> createState() => _QuestionPickerDialogState();
}

class _QuestionPickerDialogState extends ConsumerState<QuestionPickerDialog> {
  String? _source;
  String? _folder;
  final _search = TextEditingController();
  List<Activity>? _activities;
  bool _loading = false;

  /// Full activities (with items) opened for preview, by id.
  final Map<String, Activity> _full = {};
  final Set<String> _loadingFull = {};

  /// Picked item ids in the order they were ticked.
  final List<String> _picked = [];
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadList() async {
    final cid = _source;
    final folder = _folder;
    setState(() {
      _activities = null;
      _error = null;
      _loading = cid != null;
    });
    if (cid == null) return;
    try {
      final repo = ref.read(activitiesRepositoryProvider);
      final all = <Activity>[];
      String? cursor;
      do {
        final page = await repo.list(cid, folder: folder, cursor: cursor);
        all.addAll(page.items.where((a) => !a.isPeer));
        cursor = page.nextCursor;
      } while (cursor != null);
      if (mounted && _source == cid && _folder == folder) setState(() => _activities = all);
    } on Object catch (e) {
      if (mounted && _source == cid) setState(() => _error = e);
    } finally {
      if (mounted && _source == cid) setState(() => _loading = false);
    }
  }

  Future<void> _open(String aid) async {
    if (_full.containsKey(aid) || _loadingFull.contains(aid)) return;
    setState(() => _loadingFull.add(aid));
    try {
      final a = await ref.read(activitiesRepositoryProvider).get(aid);
      if (mounted) setState(() => _full[aid] = a);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loadingFull.remove(aid));
    }
  }

  void _toggle(String itemId, bool on) => setState(() => on ? _picked.add(itemId) : _picked.remove(itemId));

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await ref
          .read(coursesRepositoryProvider)
          .pickQuestions(widget.courseId, sourceCourseId: _source!, itemIds: List.of(_picked));
      if (mounted) Navigator.of(context).pop(items);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Preview of one item: prompt, options with the key, a text key, points.
  Widget _preview(BuildContext context, ActivityItem item) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [actTypeLabel(l10n, item.type), if (item.points != null) l10n.examPointsValue(formatScore(item.points))].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        for (var i = 0; i < item.options.length; i++)
          MathText(
            '${optionLetter(i)}. ${item.options[i].label}${item.options[i].isCorrect == true ? ' ✓' : ''}',
            style: theme.textTheme.bodyMedium,
          ),
        if (item.isKeyedText) Text(l10n.examKeyShown(item.textKeyAnswers.join(' / ')), style: theme.textTheme.bodyMedium),
        if (item.mediaFileId != null || item.options.any((o) => o.mediaFileId != null))
          Text(l10n.pickHasPictures, style: theme.textTheme.bodyMedium),
      ],
    );
  }

  Widget _activityTile(BuildContext context, Activity a) {
    final l10n = AppLocalizations.of(context);
    final full = _full[a.id];
    final full0 = _picked.length >= widget.room;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UObjectCard(
        child: UExpander(
          key: ValueKey('pick-activity-${a.id}'),
          leading: Icon(actTypeIcon(a.itemType), size: 20),
          title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text([actKindLabel(l10n, a), if (a.itemCount != null) l10n.pickItemCount(a.itemCount!)].join(' · ')),
          onExpansionChanged: (open) {
            if (open) _open(a.id);
          },
          children: [
            if (full == null)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: USpinner()),
              )
            else
              for (var i = 0; i < full.items.length; i++)
                UCheckRow(
                  key: ValueKey('pick-item-${full.items[i].id}'),
                  value: _picked.contains(full.items[i].id),
                  title: MathText([l10n.actItemNo(i + 1), full.items[i].prompt].join(' · '), maxLines: 3, overflow: TextOverflow.ellipsis),
                  subtitle: _preview(context, full.items[i]),
                  onChanged: _busy || (!_picked.contains(full.items[i].id) && full0) ? null : (v) => _toggle(full.items[i].id!, v),
                ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sources = ref.watch(questionSourcesProvider(widget.courseId));
    final folders = _source == null ? const <Folder>[] : (ref.watch(foldersProvider(_source!)).value ?? const <Folder>[]);
    final q = _search.text.trim().toLowerCase();
    final acts = _activities
        ?.where((a) => q.isEmpty || a.title.toLowerCase().contains(q) || a.tags.any((t) => t.toLowerCase().contains(q)))
        .toList();
    final fieldError = ErrorCodeMapper.fieldError(l10n, _error, 'item_ids');
    return UDialog(
      title: Text(l10n.pickTitle),
      content: SizedBox(
        width: 600,
        height: (MediaQuery.sizeOf(context).height * 0.7).clamp(280, 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: UHeadBody(
                head: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    USelect<String>(
                      key: const ValueKey('pick-source'),
                      value: _source,
                      label: l10n.copySourceCourse,
                      helper: l10n.pickSourceHint,
                      options: [
                        for (final c in sources.value ?? const <QuestionSource>[])
                          USelectOption(
                            c.id,
                            [
                              c.title,
                              if (c.semester != null && c.semester!.isNotEmpty) c.semester!,
                              if (c.archived) l10n.pickSourceArchived,
                            ].join(' · '),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) {
                              _source = v;
                              _folder = null;
                              _full.clear();
                              _picked.clear();
                              _loadList();
                            },
                    ),
                    if (sources.hasValue && (sources.value?.isEmpty ?? true))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(l10n.pickNoSources, key: const ValueKey('pick-no-sources'), style: theme.textTheme.bodyMedium),
                      ),
                    if (_source != null) ...[
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: USelect<String?>(
                              key: const ValueKey('pick-folder'),
                              value: _folder,
                              label: l10n.actFolder,
                              options: [
                                USelectOption<String?>(null, l10n.pickAllFolders),
                                for (final f in folders) USelectOption<String?>(f.id, f.name),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (v) {
                                      _folder = v;
                                      _loadList();
                                    },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: UTextField(
                              key: const ValueKey('pick-search'),
                              controller: _search,
                              label: l10n.pickSearch,
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.copySelected(_picked.length, widget.room),
                        key: const ValueKey('pick-count'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
                slivers: [
                  _loading
                      ? const UFillSliver(child: Center(child: USpinner()))
                      : acts == null
                      ? const SliverToBoxAdapter()
                      : acts.isEmpty
                      ? UFillSliver(
                          child: Center(child: Text(l10n.copyNoActivities, key: const ValueKey('pick-empty'))),
                        )
                      : SliverPadding(
                          padding: const EdgeInsets.only(top: 12),
                          sliver: SliverList.builder(itemCount: acts.length, itemBuilder: (context, i) => _activityTile(context, acts[i])),
                        ),
                ],
              ),
            ),
            if (fieldError != null) Text(fieldError, style: TextStyle(color: theme.colorScheme.error)),
            ErrorBanner(error: _error is Object && fieldError == null ? _error : null),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(
          key: const ValueKey('pick-submit'),
          label: l10n.pickAdd(_picked.length),
          busy: _busy,
          onPressed: _picked.isEmpty ? null : _add,
        ),
      ],
    );
  }
}

/// Icon for the editor's button.
const IconData pickFromOtherCourseIcon = AppIcons.library;
