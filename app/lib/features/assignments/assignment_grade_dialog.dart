import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../exam/exam_models.dart' show formatScore, parseScore;
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// T-HW-03: score (when the assignment has full marks) and feedback for one submission. Returns the saved
/// row, or null when cancelled. A dialog on every width, so phones and wide screens grade the same way.
Future<SubmissionRow?> showHwGradeDialog(BuildContext context, {required Assignment assignment, required SubmissionRow row}) =>
    showUDialog<SubmissionRow>(
      context: context,
      builder: (_) => _HwGradeDialog(assignment: assignment, row: row),
    );

class _HwGradeDialog extends ConsumerStatefulWidget {
  const _HwGradeDialog({required this.assignment, required this.row});
  final Assignment assignment;
  final SubmissionRow row;

  @override
  ConsumerState<_HwGradeDialog> createState() => _HwGradeDialogState();
}

class _HwGradeDialogState extends ConsumerState<_HwGradeDialog> {
  late final _score = TextEditingController(text: widget.row.score == null ? '' : formatScore(widget.row.score));
  late final _feedback = TextEditingController(text: widget.row.feedback);
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _score.dispose();
    _feedback.dispose();
    super.dispose();
  }

  double? get _max => widget.assignment.maxScore;

  /// Null when valid, else a validation key (the backend's, so both sides say the same).
  String? get _scoreError {
    if (_max == null) return null;
    final p = parseScore(_score.text, max: _max);
    if (p.error == 'exam.validation.scoreAbovePoints' || p.error == 'exam.validation.scoreRange') return 'hw.validation.scoreRange';
    return p.error;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final g = await ref
          .read(assignmentsRepositoryProvider)
          .grade(
            widget.assignment.id,
            widget.row.userId,
            score: _max == null ? null : parseScore(_score.text, max: _max).value,
            feedback: _feedback.text,
          );
      if (!mounted) return;
      toast.show(l10n.hwGradeSaved);
      Navigator.of(context).pop(widget.row.withGrade(score: g.score, feedback: g.feedback, gradedAt: g.gradedAt));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final r = widget.row;
    final max = _max;
    final local = _scoreError;
    return UDialog(
      title: Text(l10n.hwGradeTitle([if (r.seatNo != null) '${r.seatNo}', ?r.studentNo, r.displayName].join(' '))),
      scrollable: true,
      maxWidth: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ErrorBanner(error: _error),
          if (r.resubmittedAfterGrade) ...[
            Text(
              l10n.hwResubmitted,
              key: const ValueKey('hw-grade-resubmitted'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 8),
          ],
          if (max != null)
            Row(
              children: [
                SizedBox(
                  width: 160,
                  child: UTextField(
                    key: const ValueKey('hw-grade-score'),
                    controller: _score,
                    enabled: !_busy,
                    autofocus: true,
                    boxed: true,
                    label: l10n.hwScore,
                    suffixText: '/ ${formatScore(max)}',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    error: local != null ? ErrorCodeMapper.field(l10n, local) : ErrorCodeMapper.fieldError(l10n, _error, 'score'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                UIconButton(
                  key: const ValueKey('hw-grade-full'),
                  tooltip: l10n.hwGiveFullMarks,
                  onPressed: _busy ? null : () => setState(() => _score.text = formatScore(max)),
                  icon: AppIcons.checkCheck,
                ),
              ],
            ),
          const SizedBox(height: 8),
          UTextField(
            key: const ValueKey('hw-grade-feedback'),
            controller: _feedback,
            enabled: !_busy,
            boxed: true,
            minLines: 3,
            maxLines: 8,
            maxLength: 2000,
            label: l10n.hwFeedback,
            hint: l10n.hwFeedbackHint,
            error: ErrorCodeMapper.fieldError(l10n, _error, 'feedback'),
          ),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('hw-grade-save'), label: l10n.save, busy: _busy, onPressed: local == null ? _save : null),
      ],
    );
  }
}
