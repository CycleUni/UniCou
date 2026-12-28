import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_labels.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import '../activities/question_import_page.dart' show questionImportMaxRows;
import 'add_to_course_dialog.dart';
import 'practice_history.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';
import 'question_sets_section.dart';
import 'set_clear_notice.dart';
import 'set_name_dialog.dart';
import 'share_set_dialog.dart';

/// `/questions/{id}`: the questions of one set, to practise, edit, or (course staff) add to a course.
class QuestionSetPage extends ConsumerStatefulWidget {
  const QuestionSetPage({super.key, required this.setId, this.selectAll = false});
  final String setId;

  /// Opens with every question ticked (right after an import).
  final bool selectAll;

  @override
  ConsumerState<QuestionSetPage> createState() => _QuestionSetPageState();
}

class _QuestionSetPageState extends ConsumerState<QuestionSetPage> {
  /// Ticked questions while choosing what goes to a course; null = not choosing.
  Set<String>? _picked;
  late bool _pickAll = widget.selectAll;
  bool _shuffle = false;

  /// The parts to practise, by name; empty = all.
  final _parts = <String?>{};

  /// The heading of each part, to jump to.
  final _headings = <String?, GlobalKey>{};

  QuestionSetNotifier get _set => ref.read(questionSetProvider(widget.setId).notifier);

  void _back() => context.canPop() ? context.pop() : context.go(Routes.questionSets);

  Future<void> _rename(QuestionSet s) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    await showSetNameDialog<void>(
      context,
      title: l10n.qsetRename,
      initial: s.meta.title,
      onSave: (name) async {
        try {
          await _set.rename(name);
        } on Object catch (e) {
          if (!isSetConflict(e)) rethrow;
          await _set.reload();
          toast.show(l10n.qsetConflict);
        }
      },
    );
  }

  Future<void> _renamePart(String part) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    await showSetNameDialog<void>(
      context,
      title: l10n.qsetPartRename,
      label: l10n.qsetPart,
      maxLength: questionChapterMax,
      initial: part,
      onSave: (name) async {
        if (name == part) return;
        try {
          await _set.edit((items) => [for (final i in items) i.part == part ? i.inChapter(name) : i]);
          if (mounted && _parts.remove(part)) setState(() => _parts.add(name));
        } on Object catch (e) {
          if (!isSetConflict(e)) rethrow;
          await _set.reload();
          toast.show(l10n.qsetConflict);
        }
      },
    );
  }

  /// Brings the heading of [part] to the top. Rows not built yet only have estimated heights, so it is repeated until
  /// the place holds still.
  Future<void> _jump(String? part) async {
    for (var i = 0; i < 20; i++) {
      final at = _headings[part]?.currentContext;
      if (at == null || !at.mounted) return;
      final position = Scrollable.of(at).position;
      final before = position.pixels;
      await Scrollable.ensureVisible(at);
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || (position.pixels - before).abs() < 1) return;
    }
  }

  Future<void> _share() => showShareSetDialog(context, setId: widget.setId);

  Future<void> _delete(QuestionSet s) async {
    if (await deleteQuestionSet(context, ref, s.meta) && mounted) _back();
  }

  Future<void> _deleteItem(SetItem item) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final ok = await confirm(
      context,
      title: l10n.qsetDeleteQuestion,
      message: l10n.qsetDeleteQuestionMessage,
      confirmLabel: l10n.delete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _set.edit(
        (items) => [
          for (final i in items)
            if (i.id != item.id) i,
        ],
      );
    } on Object catch (e) {
      if (!isSetConflict(e) || !mounted) return toast.showError(l10n, e);
      try {
        await _set.reload();
        toast.show(l10n.qsetConflict);
      } on Object catch (e) {
        toast.showError(l10n, e);
      }
    }
  }

  Future<void> _addToCourse(QuestionSet s) async {
    final chosen = [
      for (final i in partOrder(s.items))
        if (_picked!.contains(i.id)) i,
    ];
    final added = await showAddToCourseDialog(
      context,
      setId: widget.setId,
      itemIds: [for (final i in chosen) i.id],
      pictures: {for (final i in chosen) ...i.pictures}.length,
    );
    if (added && mounted) setState(() => _picked = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final loaded = ref.watch(questionSetProvider(widget.setId));
    final s = loaded.value;
    if (_pickAll && s != null) {
      _pickAll = false;
      if (s.items.isNotEmpty) _picked = {for (final i in s.items) i.id};
    }
    final parts = s == null ? const <SetPart>[] : setParts(s.items);
    return UPage(
      leading: UBackButton(onPressed: _back),
      strip: parts.length < 2 ? null : _jumpBar(l10n, parts),
      title: Text(s?.meta.title ?? l10n.questionsMine),
      actions: [
        if (s != null)
          UMenuButton<VoidCallback>(
            key: const ValueKey('qset-page-menu'),
            tooltip: l10n.qsetMenu(s.meta.title),
            onSelected: (action) => action(),
            items: [
              UMenuItem(key: const ValueKey('qset-rename'), value: () => _rename(s), icon: AppIcons.pencil, label: l10n.rename),
              UMenuItem(key: const ValueKey('qset-menu-share'), value: _share, icon: AppIcons.share2, label: l10n.qsetShareTitle),
              UMenuItem(
                key: const ValueKey('qset-delete'),
                value: () => _delete(s),
                icon: AppIcons.trash2,
                label: l10n.qsetDeleteTitle,
                destructive: true,
              ),
            ],
          ),
      ],
      bottomBar: s == null || _picked == null ? null : _pickBar(l10n, s),
      onRefresh: _set.reload,
      body: switch (loaded) {
        AsyncValue(:final value?) => _body(l10n, value),
        AsyncValue(:final error?) => ErrorView(
          error: error,
          describe: ErrorCodeMapper.describe,
          onRetry: () => ref.invalidate(questionSetProvider(widget.setId)),
        ),
        _ => const ULoading(),
      },
    );
  }

  String _partName(AppLocalizations l10n, String? part) => part ?? l10n.qsetPartNone;

  Widget _jumpBar(AppLocalizations l10n, List<SetPart> parts) => Semantics(
    container: true,
    label: l10n.qsetPartJump,
    child: SingleChildScrollView(
      key: const ValueKey('qset-jump'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final (i, p) in parts.indexed)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: UChip(key: ValueKey('qset-jump-$i'), label: _partName(l10n, p.name), onSelected: (_) => _jump(p.name)),
              ),
            ),
        ],
      ),
    ),
  );

  /// The head, then each part's heading and its questions, numbered through the set. Only the rows on screen are built.
  Widget _body(AppLocalizations l10n, QuestionSet s) {
    final parts = setParts(s.items);
    // A set without chapters has no headings.
    final headed = parts.any((p) => p.name != null);
    Widget centred(Widget child, {bool gap = false}) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SizedBox(
          width: double.infinity,
          child: gap ? Padding(padding: const EdgeInsets.only(bottom: 12), child: child) : child,
        ),
      ),
    );
    final slivers = <Widget>[SliverToBoxAdapter(child: centred(_head(l10n, s, parts), gap: true))];
    var first = 0;
    for (final (n, p) in parts.indexed) {
      final start = first;
      if (headed) {
        slivers.add(
          SliverToBoxAdapter(
            key: _headings[p.name] ??= GlobalKey(),
            child: centred(Padding(padding: const EdgeInsets.only(top: 20), child: _partHead(l10n, n, p)), gap: true),
          ),
        );
      }
      slivers.add(
        SliverList.builder(
          key: ValueKey('qset-part-${p.name}'),
          itemCount: p.items.length,
          itemBuilder: (context, i) => centred(_row(l10n, s, p.items[i], start + i, first: i == 0)),
        ),
      );
      first += p.items.length;
    }
    return CustomScrollView(
      key: const ValueKey('qset-items'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(16) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
      ],
    );
  }

  Widget _partHead(AppLocalizations l10n, int index, SetPart p) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: PartHeading(l10n.qsetPartHeading(_partName(l10n, p.name), p.items.length), key: ValueKey('qset-part-head-$index'))),
      if (p.name case final name? when _picked == null)
        UIconButton(
          key: ValueKey('qset-part-rename-$index'),
          icon: AppIcons.pencil,
          tooltip: l10n.qsetPartRename,
          onPressed: () => _renamePart(name),
        ),
    ],
  );

  Widget _head(AppLocalizations l10n, QuestionSet s, List<SetPart> parts) {
    final text = Theme.of(context).textTheme;
    final max = ref.watch(appConfigProvider.select((c) => c.questionSetItemsMax));
    final full = s.items.length >= max;
    final notice = SetClearNotice(clearAt: s.meta.clearAt);
    void addQuestion() => context.go(Routes.questionEdit(widget.setId));
    if (s.items.isEmpty) {
      final add = UButton(
        key: const ValueKey('qset-add-question'),
        onPressed: full ? null : addQuestion,
        icon: AppIcons.plus,
        label: Text(l10n.qsetAddQuestion),
      );
      return Column(
        children: [
          notice,
          EmptyView(icon: AppIcons.fileQuestionMark, message: l10n.qsetEmptyItems, action: add),
        ],
      );
    }
    if (_picked != null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(l10n.qsetSelectQuestions, style: text.titleMedium),
      );
    }
    // Parts gone meanwhile do not count.
    final chosen = [
      for (final (i, p) in parts.indexed)
        if (_parts.contains(p.name)) i,
    ];
    final practised = chosen.isEmpty ? s.items : [for (final i in chosen) ...parts[i].items];
    final wrong = practised.where((i) => s.progress[i.id]?.lastCorrect == false).length;
    final canAdd = ref.watch(staffCoursesProvider).isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        notice,
        UObjectCard(
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Semantics(header: true, child: Text(l10n.qsetPractice, style: text.titleMedium)),
              ),
              if (parts.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      UChip(
                        key: const ValueKey('qset-parts-all'),
                        label: l10n.qsetPartsAll,
                        selected: chosen.isEmpty,
                        onSelected: (_) => setState(_parts.clear),
                      ),
                      for (final (i, p) in parts.indexed)
                        UChip(
                          key: ValueKey('qset-parts-$i'),
                          label: _partName(l10n, p.name),
                          selected: _parts.contains(p.name),
                          onSelected: (v) => setState(() => v ? _parts.add(p.name) : _parts.remove(p.name)),
                        ),
                    ],
                  ),
                ),
              UCheckRow(
                key: const ValueKey('qset-shuffle'),
                title: Text(l10n.qsetShuffle),
                value: _shuffle,
                onChanged: (v) => setState(() => _shuffle = v),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    UButton(
                      key: const ValueKey('qset-practice-all'),
                      onPressed: () => context.go(Routes.questionPractice(widget.setId, shuffle: _shuffle, parts: chosen)),
                      icon: AppIcons.play,
                      label: Text(chosen.isEmpty ? l10n.qsetPracticeAll(s.items.length) : l10n.qsetPracticeParts(practised.length)),
                    ),
                    if (wrong > 0)
                      UButton.secondary(
                        key: const ValueKey('qset-practice-wrong'),
                        onPressed: () => context.go(Routes.questionPractice(widget.setId, wrong: true, shuffle: _shuffle, parts: chosen)),
                        label: Text(l10n.qsetPracticeWrong(wrong)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ActionBar.of(
          padding: EdgeInsets.zero,
          inline: 3,
          actions: [
            PageAction(
              key: const ValueKey('qset-add-question'),
              onPressed: full ? null : addQuestion,
              icon: AppIcons.plus,
              label: l10n.qsetAddQuestion,
            ),
            if (canAdd)
              PageAction(
                key: const ValueKey('qset-choose'),
                onPressed: () => setState(() => _picked = {}),
                icon: AppIcons.graduationCap,
                label: l10n.qsetAddToCourse,
              ),
            PageAction(
              key: const ValueKey('qset-share'),
              onPressed: _share,
              icon: AppIcons.share2,
              label: s.shareToken == null ? l10n.qsetShare : l10n.qsetShared,
            ),
          ],
        ),
        if (full) Text(l10n.qsetFull(max), style: text.bodyMedium),
        if (s.history.isNotEmpty) PracticeHistory(s.history),
      ],
    );
  }

  Widget _row(AppLocalizations l10n, QuestionSet s, SetItem item, int index, {required bool first}) {
    final picked = _picked;
    final progress = s.progress[item.id];
    final title = MathText('${index + 1}. ${item.prompt}', maxLines: 3, overflow: TextOverflow.ellipsis);
    final details = Text(
      [
        actTypeLabel(l10n, item.type),
        if (item.correctIds.isEmpty && item.acceptedAnswers.isEmpty) l10n.qsetNoKey,
        if (progress != null) progress.lastCorrect ? l10n.qsetLastRight : l10n.qsetLastWrong,
      ].join(' · '),
    );
    final pictures = [
      if (item.mediaFileId case final f?) MediaImage(fileId: f, height: 64, label: l10n.actPromptImage),
      for (final (i, o) in item.options.indexed)
        if (o.mediaFileId case final f?) MediaImage(fileId: f, height: 48, label: l10n.actOption(optionLetter(i))),
    ];
    final subtitle = pictures.isEmpty
        ? details
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              details,
              const SizedBox(height: 8),
              // While choosing, a tap on a picture ticks the question like the rest of the row.
              IgnorePointer(
                ignoring: picked != null,
                child: Wrap(spacing: 8, runSpacing: 8, children: pictures),
              ),
            ],
          );
    if (picked != null) {
      final chosen = picked.contains(item.id);
      return MergeSemantics(
        child: UListRow(
          key: ValueKey('qset-pick-${item.id}'),
          first: first,
          selected: chosen,
          threeLine: true,
          leading: ExcludeFocus(
            child: UCheckbox(value: chosen, onChanged: (v) => setState(() => v ? picked.add(item.id) : picked.remove(item.id))),
          ),
          title: title,
          subtitle: subtitle,
          onTap: () => setState(() => chosen ? picked.remove(item.id) : picked.add(item.id)),
        ),
      );
    }
    return UListRow(
      key: ValueKey('qset-item-${item.id}'),
      first: first,
      title: title,
      subtitle: subtitle,
      threeLine: true,
      onTap: () => context.go(Routes.questionEdit(widget.setId, item.id)),
      trailing: UIconButton(
        key: ValueKey('qset-item-delete-${item.id}'),
        icon: AppIcons.trash2,
        tooltip: l10n.qsetDeleteQuestion,
        onPressed: () => _deleteItem(item),
      ),
    );
  }

  Widget _pickBar(AppLocalizations l10n, QuestionSet s) {
    final picked = _picked!;
    final all = picked.length == s.items.length;
    final tooMany = picked.length > questionImportMaxRows;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Semantics(liveRegion: true, child: Text(l10n.qsetSelected(picked.length), key: const ValueKey('qset-picked'))),
            if (tooMany) Text(l10n.qsetAddMax(questionImportMaxRows), key: const ValueKey('qset-add-max')),
            UButton.quiet(
              key: const ValueKey('qset-pick-all'),
              onPressed: () => setState(() => _picked = all ? {} : {for (final i in s.items) i.id}),
              label: Text(all ? l10n.qsetSelectNone : l10n.qsetSelectAll),
            ),
            UButton.quiet(onPressed: () => setState(() => _picked = null), label: Text(l10n.cancel)),
            UButton(
              key: const ValueKey('qset-add-to-course'),
              onPressed: picked.isEmpty || tooMany ? null : () => _addToCourse(s),
              label: Text(l10n.qsetAddToCourse),
            ),
          ],
        ),
      ),
    );
  }
}
