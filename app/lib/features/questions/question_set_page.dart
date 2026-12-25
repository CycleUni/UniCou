import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_labels.dart';
import 'add_to_course_dialog.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';
import 'question_sets_section.dart';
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
    final ids = [
      for (final i in s.items)
        if (_picked!.contains(i.id)) i.id,
    ];
    final added = await showAddToCourseDialog(context, setId: widget.setId, itemIds: ids);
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
    return UPage(
      leading: UBackButton(onPressed: _back),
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

  Widget _body(AppLocalizations l10n, QuestionSet s) => ListView.builder(
    key: const ValueKey('qset-items'),
    padding: const EdgeInsets.all(16),
    itemCount: s.items.length + 1,
    itemBuilder: (context, i) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(padding: const EdgeInsets.only(bottom: 12), child: i == 0 ? _head(l10n, s) : _row(l10n, s, i - 1)),
      ),
    ),
  );

  Widget _head(AppLocalizations l10n, QuestionSet s) {
    final text = Theme.of(context).textTheme;
    final full = s.items.length >= questionSetMaxItems;
    final add = UButton.quiet(
      key: const ValueKey('qset-add-question'),
      onPressed: full ? null : () => context.go(Routes.questionEdit(widget.setId)),
      icon: AppIcons.plus,
      label: Text(l10n.qsetAddQuestion),
    );
    if (s.items.isEmpty) {
      return EmptyView(icon: AppIcons.fileQuestionMark, message: l10n.qsetEmptyItems, action: add);
    }
    if (_picked != null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(l10n.qsetSelectQuestions, style: text.titleMedium),
      );
    }
    final wrong = s.wrongItems.length;
    final canAdd = ref.watch(staffCoursesProvider).isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UObjectCard(
          padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Semantics(header: true, child: Text(l10n.qsetPractice, style: text.titleMedium)),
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
                      onPressed: () => context.go(Routes.questionPractice(widget.setId, shuffle: _shuffle)),
                      icon: AppIcons.play,
                      label: Text(l10n.qsetPracticeAll(s.items.length)),
                    ),
                    if (wrong > 0)
                      UButton.secondary(
                        key: const ValueKey('qset-practice-wrong'),
                        onPressed: () => context.go(Routes.questionPractice(widget.setId, wrong: true, shuffle: _shuffle)),
                        label: Text(l10n.qsetPracticeWrong(wrong)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (canAdd)
              UButton.secondary(
                key: const ValueKey('qset-choose'),
                onPressed: () => setState(() => _picked = {}),
                label: Text(l10n.qsetAddToCourse),
              ),
            UButton.secondary(
              key: const ValueKey('qset-share'),
              onPressed: _share,
              icon: AppIcons.share2,
              label: Text(s.shareToken == null ? l10n.qsetShare : l10n.qsetShared),
            ),
            add,
          ],
        ),
        if (full) Text(l10n.qsetFull(questionSetMaxItems), style: text.bodyMedium),
      ],
    );
  }

  Widget _row(AppLocalizations l10n, QuestionSet s, int index) {
    final item = s.items[index];
    final picked = _picked;
    final progress = s.progress[item.id];
    final title = MathText('${index + 1}. ${item.prompt}', maxLines: 3, overflow: TextOverflow.ellipsis);
    final subtitle = Text(
      [
        actTypeLabel(l10n, item.type),
        if (item.chapter case final c? when c.isNotEmpty) c,
        if (item.correctIds.isEmpty && item.acceptedAnswers.isEmpty) l10n.qsetNoKey,
        if (progress != null) progress.lastCorrect ? l10n.qsetLastRight : l10n.qsetLastWrong,
      ].join(' · '),
    );
    if (picked != null) {
      return UObjectCard(
        selected: picked.contains(item.id),
        child: UCheckRow(
          key: ValueKey('qset-pick-${item.id}'),
          title: title,
          subtitle: subtitle,
          value: picked.contains(item.id),
          onChanged: (v) => setState(() => v ? picked.add(item.id) : picked.remove(item.id)),
        ),
      );
    }
    return UObjectRow(
      key: ValueKey('qset-item-${item.id}'),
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
            UButton.quiet(
              key: const ValueKey('qset-pick-all'),
              onPressed: () => setState(() => _picked = all ? {} : {for (final i in s.items) i.id}),
              label: Text(all ? l10n.qsetSelectNone : l10n.qsetSelectAll),
            ),
            UButton.quiet(onPressed: () => setState(() => _picked = null), label: Text(l10n.cancel)),
            UButton(
              key: const ValueKey('qset-add-to-course'),
              onPressed: picked.isEmpty ? null : () => _addToCourse(s),
              label: Text(l10n.qsetAddToCourse),
            ),
          ],
        ),
      ),
    );
  }
}
