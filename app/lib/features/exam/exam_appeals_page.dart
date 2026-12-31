import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_page_nav.dart';
import 'exam_repository.dart';
import 'my_corrections_card.dart';
import 'score_correction_models.dart';

/// Keyed by (course, exam); read again when a student appeals or a paper is graded.
final examAppealsProvider = FutureProvider.autoDispose.family<ExamAppeals, (String, String)>((ref, key) {
  listenCourseChangedRef(ref, key.$1, 'grades', ref.invalidateSelf);
  return ref.watch(examRepositoryProvider).appeals(key.$2);
});

/// How many appeals wait for an answer (0 while it is read).
int openAppeals(WidgetRef ref, String courseId, String activityId) =>
    ref.watch(examAppealsProvider((courseId, activityId))).value?.results.where((a) => a.status == 'open').length ?? 0;

/// The way to the appeals of a settled exam, with how many wait for an answer.
class ExamAppealsButton extends ConsumerWidget {
  const ExamAppealsButton({super.key, required this.courseId, required this.activityId, required this.onPressed});
  final String courseId;
  final String activityId;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final open = openAppeals(ref, courseId, activityId);
    return UButton.secondary(
      key: const ValueKey('exam-appeals'),
      onPressed: onPressed,
      icon: AppIcons.messageSquareQuote,
      label: Text(open == 0 ? l10n.appealsTitle : l10n.appealsOpenCount(open)),
    );
  }
}

/// SDD §22.58.7 (`/courses/{cid}/activities/{aid}/appeals`, teaching staff): the appeals, the open ones first. Accepting
/// changes no score: the buttons beside it lead to the question's grading and correction.
class ExamAppealsPage extends ConsumerStatefulWidget {
  const ExamAppealsPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ExamAppealsPage> createState() => _ExamAppealsPageState();
}

class _ExamAppealsPageState extends ConsumerState<ExamAppealsPage> {
  Object? _error;

  (String, String) get _key => (widget.courseId, widget.activityId);

  Future<void> _write(Future<void> Function(ExamRepository repo) write) async {
    setState(() => _error = null);
    try {
      await write(ref.read(examRepositoryProvider));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
    if (mounted) ref.invalidate(examAppealsProvider(_key));
  }

  Future<void> _answer(ExamAppeal a, {required bool accept}) async {
    final text = await showUDialog<String>(
      context: context,
      builder: (_) => _AnswerDialog(accept: accept),
    );
    if (text == null || !mounted) return;
    await _write((repo) => repo.answerAppeal(widget.activityId, a.id, accept: accept, text: text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final data = ref.watch(examAppealsProvider(_key));
    final value = data.value;
    final theme = Theme.of(context);
    final page = '/courses/${widget.courseId}/activities/${widget.activityId}';
    return UPage(
      title: Text(l10n.appealsTitle),
      strip: const ActivityPageNav(),
      body: value == null
          ? (data.hasError ? ErrorView(error: data.error!, onRetry: () => ref.invalidate(examAppealsProvider(_key))) : const ULoading())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                USwitchRow(
                  key: const ValueKey('appeals-enabled'),
                  title: Text(l10n.appealsEnabled),
                  value: value.enabled,
                  onChanged: (v) => _write((repo) => repo.setAppeals(widget.activityId, enabled: v)),
                ),
                if (_error != null) ErrorBanner(error: _error!),
                if (value.results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(l10n.appealsEmpty, key: const ValueKey('appeals-empty')),
                  ),
                for (final (i, a) in value.results.indexed)
                  UObjectCard(
                    key: ValueKey('appeal-$i'),
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text([a.name, ?a.studentNo].join(' · '), style: theme.textTheme.titleMedium),
                        Text(
                          '${l10n.appealQuestion(a.itemNo)} · ${appealCategoryLabel(l10n, a.category)}',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        Text(a.text),
                        const SizedBox(height: 8),
                        if (a.status != 'open') ...[
                          Text(a.status == 'accepted' ? l10n.appealAccepted : l10n.appealRejected, style: theme.textTheme.labelLarge),
                          if (a.answer != null) Text(a.answer!),
                        ],
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (a.status == 'open') ...[
                              UButton(
                                key: ValueKey('appeal-accept-$i'),
                                onPressed: () => _answer(a, accept: true),
                                label: Text(l10n.appealAccept),
                              ),
                              UButton.secondary(
                                key: ValueKey('appeal-reject-$i'),
                                onPressed: () => _answer(a, accept: false),
                                label: Text(l10n.appealReject),
                              ),
                            ],
                            if (a.status != 'rejected') ...[
                              UButton.quiet(
                                key: ValueKey('appeal-grade-$i'),
                                onPressed: () => context.push('$page/grading'),
                                label: Text(l10n.gradingTitle),
                              ),
                              UButton.quiet(
                                key: ValueKey('appeal-correct-$i'),
                                onPressed: () => context.push('$page/corrections'),
                                label: Text(l10n.corrTitle),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// The answer's text: needed for a refusal.
class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog({required this.accept});
  final bool accept;

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = _text.text.trim();
    return UDialog(
      title: Text(widget.accept ? l10n.appealAccept : l10n.appealReject),
      scrollable: true,
      content: UTextField(
        key: const ValueKey('appeal-answer'),
        controller: _text,
        minLines: 3,
        maxLines: 8,
        maxLength: 1000,
        label: l10n.appealAnswer,
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('appeal-answer-send'),
          onPressed: !widget.accept && text.isEmpty ? null : () => Navigator.of(context).pop(text),
          label: Text(l10n.appealSend),
        ),
      ],
    );
  }
}
