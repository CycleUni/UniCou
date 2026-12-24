import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../exam/exam_models.dart' show formatScore, parseScore;
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// T-HW-03: score (when the assignment has full marks) and feedback for one submission. Returns the saved
/// row, or null when cancelled. A dialog on every width, so phones and wide screens grade the same way.
///
/// D52 grading continuity: pass [rows] (the submitted rows, in list order) and the dialog gains
/// previous / next student switching plus "save and grade next", so a class is graded without
/// reopening the dialog per student. Each saved row is reported through [onSaved] as it is saved;
/// the returned row is the last one saved.
Future<SubmissionRow?> showHwGradeDialog(
  BuildContext context, {
  required Assignment assignment,
  required SubmissionRow row,
  List<SubmissionRow> rows = const [],
  void Function(SubmissionRow saved)? onSaved,
}) => showUDialog<SubmissionRow>(
  context: context,
  builder: (_) => _HwGradeDialog(assignment: assignment, row: row, rows: rows, onSaved: onSaved),
);

class _HwGradeDialog extends ConsumerStatefulWidget {
  const _HwGradeDialog({required this.assignment, required this.row, this.rows = const [], this.onSaved});
  final Assignment assignment;
  final SubmissionRow row;

  /// Submitted rows in list order, for previous / next switching; empty = single-student dialog.
  final List<SubmissionRow> rows;
  final void Function(SubmissionRow saved)? onSaved;

  @override
  ConsumerState<_HwGradeDialog> createState() => _HwGradeDialogState();
}

class _HwGradeDialogState extends ConsumerState<_HwGradeDialog> {
  /// The student being graded; switching replaces it (D52). Saved rows are kept in [_saved] so
  /// stepping back shows the grade just given, not the stale list copy.
  late SubmissionRow _row = widget.row;
  final Map<String, SubmissionRow> _saved = {};
  SubmissionRow? _lastSaved;
  late final _score = TextEditingController(text: _scoreText(_row));
  late final _feedback = TextEditingController(text: _row.feedback);
  bool _busy = false;
  Object? _error;

  static String _scoreText(SubmissionRow r) => r.score == null ? '' : formatScore(r.score);

  int get _index => widget.rows.indexWhere((r) => r.userId == _row.userId);
  bool get _hasPrev => _index > 0;
  bool get _hasNext => _index >= 0 && _index < widget.rows.length - 1;

  bool get _dirty => _score.text != _scoreText(_row) || _feedback.text != _row.feedback;

  void _show(SubmissionRow r) {
    setState(() {
      _row = _saved[r.userId] ?? r;
      _score.text = _scoreText(_row);
      _feedback.text = _row.feedback;
      _error = null;
    });
  }

  /// Previous / next student. Unsaved edits ask first (the same wording as exam grading).
  Future<void> _step(int delta) async {
    final i = _index + delta;
    if (i < 0 || i >= widget.rows.length || _busy) return;
    if (_dirty) {
      final l10n = AppLocalizations.of(context);
      final ok = await confirm(
        context,
        title: l10n.gradingUnsavedTitle,
        message: l10n.gradingUnsavedMessage,
        confirmLabel: l10n.gradingDiscard,
      );
      if (!ok || !mounted) return;
    }
    _show(widget.rows[i]);
  }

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

  /// Saves the current student. With [advance] and a next student, the dialog stays open on that
  /// student (D52); otherwise it closes with the saved row.
  Future<void> _save({bool advance = false}) async {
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
            _row.userId,
            score: _max == null ? null : parseScore(_score.text, max: _max).value,
            feedback: _feedback.text,
          );
      if (!mounted) return;
      final saved = _row.withGrade(score: g.score, feedback: g.feedback, gradedAt: g.gradedAt);
      _saved[saved.userId] = saved;
      _lastSaved = saved;
      widget.onSaved?.call(saved);
      toast.show(l10n.hwGradeSaved);
      if (advance && _hasNext) {
        _show(widget.rows[_index + 1]);
      } else {
        Navigator.of(context).pop(saved);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final r = _row;
    final max = _max;
    final local = _scoreError;
    // Esc or a tap outside would lose the score and the comment typed so far.
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: Listenable.merge([_score, _feedback]),
      popResult: _lastSaved,
      child: UDialog(
        title: Row(
          children: [
            if (widget.rows.length > 1)
              UIconButton(
                key: const ValueKey('hw-grade-prev'),
                tooltip: l10n.gradingPrev,
                onPressed: _busy || !_hasPrev ? null : () => _step(-1),
                icon: AppIcons.chevronLeft,
              ),
            Expanded(child: Text(l10n.hwGradeTitle([if (r.seatNo != null) '${r.seatNo}', ?r.studentNo, r.displayName].join(' ')))),
            if (widget.rows.length > 1) ...[
              Text('${_index + 1} / ${widget.rows.length}', key: const ValueKey('hw-grade-position')),
              UIconButton(
                key: const ValueKey('hw-grade-next'),
                tooltip: l10n.gradingNext,
                onPressed: _busy || !_hasNext ? null : () => _step(1),
                icon: AppIcons.chevronRight,
              ),
            ],
          ],
        ),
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
          UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).maybePop(_lastSaved), label: Text(l10n.cancel)),
          if (_hasNext)
            UButton.secondary(
              key: const ValueKey('hw-grade-save-next'),
              onPressed: local == null && !_busy ? () => _save(advance: true) : null,
              label: Text(l10n.hwGradeSaveNext),
            ),
          SubmitButton(key: const ValueKey('hw-grade-save'), label: l10n.save, busy: _busy, onPressed: local == null ? _save : null),
        ],
      ),
    );
  }
}
