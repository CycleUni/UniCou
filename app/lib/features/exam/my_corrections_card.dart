import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/realtime/course_changed.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'exam_models.dart';
import 'exam_repository.dart';
import 'score_correction_models.dart';

/// Keyed by (course, exam). A change of my scores (a correction, a grade after the results are shown) reads the list again: the
/// server hints me only once I may see scores (docs/02-SDD.md 9.4.5), spread over 0..2 s.
final _myScoresProvider = FutureProvider.autoDispose.family<MyScores, (String, String)>((ref, key) {
  listenCourseChangedRef(ref, key.$1, 'grades', ref.invalidateSelf);
  return ref.watch(examRepositoryProvider).myScores(key.$2);
});

/// SDD §22.58, the student's side: each correction that touched my paper, with the teacher's reason and my score
/// before and after. Nothing is shown when there is none (or while it cannot be read).
class MyCorrectionsCard extends ConsumerWidget {
  const MyCorrectionsCard({super.key, required this.courseId, required this.activityId, required this.itemIds});
  final String courseId;
  final String activityId;

  /// The paper's items in the order this student sees them (a shuffled paper numbers them its own way).
  final List<String> itemIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(_myScoresProvider((courseId, activityId))).value?.corrections ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UObjectCard(
      key: const ValueKey('my-corrections'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.corrMineTitle, style: theme.textTheme.titleMedium),
          for (final c in list)
            Padding(
              key: ValueKey('my-correction-${c.id}'),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.corrMineLine(
                      itemIds.contains(c.itemId) ? itemIds.indexOf(c.itemId) + 1 : c.itemNo,
                      formatScore(c.itemBefore ?? 0),
                      formatScore(c.itemAfter ?? 0),
                      formatScore(c.totalBefore ?? 0),
                      formatScore(c.totalAfter ?? 0),
                    ),
                  ),
                  Text(l10n.corrReasonShown(c.reason), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// SDD §22.58.6 and §22.58.7, under one question of my published paper: who scored it, what a later version changed, and my
/// appeal about it. From the same read as [MyCorrectionsCard].
class MyQuestionRecord extends ConsumerWidget {
  const MyQuestionRecord({super.key, required this.courseId, required this.activityId, required this.itemId, required this.number});
  final String courseId;
  final String activityId;
  final String itemId;
  final int number;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(_myScoresProvider((courseId, activityId))).value?.questions[itemId];
    if (q == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final soft = theme.textTheme.bodySmall?.copyWith(color: context.appColors.inkSoft);
    final appeal = q.appeal;
    final by = switch (q.by) {
      'full' => l10n.corrOpFullCredit,
      'person' => l10n.scoreByPerson,
      'key' => l10n.scoreByKey,
      _ => null,
    };
    return Padding(
      key: ValueKey('my-question-$number'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: by == null ? const SizedBox.shrink() : Text(by, style: soft)),
              if (q.canAppeal)
                UButton.quiet(
                  key: ValueKey('my-appeal-$number'),
                  onPressed: () async {
                    final sent = await showUDialog<bool>(
                      context: context,
                      builder: (_) => _AppealDialog(activityId: activityId, itemId: itemId),
                    );
                    if (sent == true) ref.invalidate(_myScoresProvider((courseId, activityId)));
                  },
                  label: Text(l10n.appealAsk),
                ),
            ],
          ),
          for (final c in q.changes)
            Text([l10n.scoreChanged(formatScore(c.from ?? 0), formatScore(c.to ?? 0)), ?c.reason].join(' · '), style: soft),
          if (appeal != null) ...[
            const SizedBox(height: 8),
            Text(switch (appeal.status) {
              'accepted' => l10n.appealAccepted,
              'rejected' => l10n.appealRejected,
              _ => l10n.appealOpen,
            }, style: theme.textTheme.labelLarge),
            Text('${appealCategoryLabel(l10n, appeal.category)} · ${appeal.text}', style: theme.textTheme.bodyMedium),
            if (appeal.answer != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(appeal.answer!, style: theme.textTheme.bodyMedium),
              ),
          ],
        ],
      ),
    );
  }
}

String appealCategoryLabel(AppLocalizations l10n, String category) => switch (category) {
  'key' => l10n.appealCategoryKey,
  'grading' => l10n.appealCategoryGrading,
  _ => l10n.appealCategoryOther,
};

class _AppealDialog extends ConsumerStatefulWidget {
  const _AppealDialog({required this.activityId, required this.itemId});
  final String activityId;
  final String itemId;

  @override
  ConsumerState<_AppealDialog> createState() => _AppealDialogState();
}

class _AppealDialogState extends ConsumerState<_AppealDialog> {
  final _text = TextEditingController();
  String _category = 'grading';
  bool _busy = false;
  Object? _error;

  /// One key per content: a retry sends the same appeal once.
  String _key = const Uuid().v7();
  String _keyFor = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    final content = '$_category\n$text';
    if (content != _keyFor) {
      _key = const Uuid().v7();
      _keyFor = content;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(examRepositoryProvider)
          .appeal(widget.activityId, widget.itemId, category: _category, text: text, idempotencyKey: _key);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.appealAsk),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          USelect<String>(
            key: const ValueKey('appeal-category'),
            label: l10n.appealCategory,
            value: _category,
            options: [
              for (final c in const ['key', 'grading', 'other']) USelectOption(c, appealCategoryLabel(l10n, c)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _category = v),
          ),
          const SizedBox(height: 12),
          UTextField(
            key: const ValueKey('appeal-text'),
            controller: _text,
            enabled: !_busy,
            minLines: 3,
            maxLines: 8,
            maxLength: 1000,
            label: l10n.appealText,
            onChanged: (_) => setState(() {}),
          ),
          if (_error != null) ErrorBanner(error: _error!),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('appeal-send'),
          busy: _busy,
          onPressed: _text.text.trim().length < 10 ? null : _send,
          label: Text(l10n.appealSend),
        ),
      ],
    );
  }
}
