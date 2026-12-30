import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_download.dart';
import '../../shared/uploads/upload_policy.dart' show formatBytes;
import '../../shared/widgets/confirm_dialog.dart';
import '../exam/exam_models.dart' show formatScore, parseScore;
import 'assignment_links.dart';
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// T-HW-03: score (when the assignment has full marks) and feedback for one submission. Returns the saved
/// row, or null when cancelled. A dialog on every width, so phones and wide screens grade the same way.
///
/// D52 grading continuity: pass [rows] (the submitted rows, in list order) and the dialog gains
/// previous / next student switching plus "save and grade next", so a class is graded without
/// reopening the dialog per student. Each saved row is reported through [onSaved] as it is saved (and a row read again
/// after the student handed in anew);
/// the returned row is the last one saved.
///
/// What the student handed in is listed on top and opens from here. Enter in the score saves and goes on (saves and closes on
/// the last student), Ctrl+S / ⌘S saves and closes.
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
  final _scoreFocus = FocusNode();
  final _feedbackFocus = FocusNode();
  bool _busy = false;
  Object? _error;

  /// The last save was refused because the student had replaced what was on screen.
  bool _handedInAgain = false;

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
      _handedInAgain = false;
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
    _scoreFocus.dispose();
    _feedbackFocus.dispose();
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
  Future<void> _save({bool advance = false, bool fromKeys = false}) async {
    if (_busy || _scoreError != null) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    // The fields are switched off while the request runs, which takes the focus from them.
    final typing = _scoreFocus.hasFocus
        ? _scoreFocus
        : _feedbackFocus.hasFocus
        ? _feedbackFocus
        : null;
    FocusNode? focus;
    setState(() {
      _busy = true;
      _error = null;
      _handedInAgain = false;
    });
    try {
      final g = await ref
          .read(assignmentsRepositoryProvider)
          .grade(
            widget.assignment.id,
            _row.userId,
            score: _max == null ? null : parseScore(_score.text, max: _max).value,
            feedback: _feedback.text,
            version: _row.version,
          );
      if (!mounted) return;
      final saved = _row.withGrade(score: g.score, feedback: g.feedback, gradedAt: g.gradedAt);
      _saved[saved.userId] = saved;
      _lastSaved = saved;
      widget.onSaved?.call(saved);
      toast.show(l10n.hwGradeSaved);
      if (advance && _hasNext) {
        _show(widget.rows[_index + 1]);
        focus = _max == null ? typing : _scoreFocus;
      } else {
        Navigator.of(context).pop(saved);
      }
    } on Object catch (e) {
      if (e is AppError && e.code == 'common.errConflict') {
        await _reloadRow();
      } else if (mounted) {
        setState(() => _error = e);
      }
      if (fromKeys) focus = typing;
    } finally {
      if (mounted) setState(() => _busy = false);
      if (focus != null) _focusWhenEnabled(focus);
    }
  }

  /// The student handed in again while being graded: reads their row as it is now, so that the new files show and the next
  /// save is for them. What was typed stays.
  Future<void> _reloadRow() async {
    if (!mounted) return;
    final repo = ref.read(assignmentsRepositoryProvider);
    final uid = _row.userId;
    SubmissionRow? fresh;
    Object? failed;
    try {
      String? cursor;
      do {
        final page = await repo.submissions(widget.assignment.id, cursor: cursor);
        fresh = page.items.where((r) => r.userId == uid).firstOrNull;
        cursor = page.nextCursor;
      } while (fresh == null && cursor != null);
    } on Object catch (e) {
      failed = e;
    }
    if (!mounted) return;
    setState(() {
      // Not read: the old version stays (the next save is refused again), and the old files are not shown as current.
      _row = _saved[uid] = fresh ?? _row.copyWith(filesStale: true);
      _handedInAgain = true;
      _error = failed;
    });
    if (fresh != null) widget.onSaved?.call(fresh);
  }

  /// Puts the cursor in [node], whose field is enabled again from the next frame; a score is selected, ready to be typed over.
  void _focusWhenEnabled(FocusNode node) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _busy) return;
    if (node == _scoreFocus) _score.selection = TextSelection(baseOffset: 0, extentOffset: _score.text.length);
    node.requestFocus();
  });

  /// Enter in the score: what "Save and grade next" does, or "Save" on the last student.
  void _enter() {
    // This Enter picks a word of the input method.
    if (_score.value.composing.isValid && !_score.value.composing.isCollapsed) return;
    unawaited(_save(advance: true, fromKeys: true));
  }

  /// Holding Enter is one Enter, not one per student.
  static KeyEventResult _swallowRepeat(FocusNode _, KeyEvent e) =>
      e is KeyRepeatEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  /// The files handed in, each with a button that opens it (the App's download, as in the list behind this dialog).
  Widget _files(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = _row;
    if (r.filesStale) return Text(l10n.hwFilesStale, key: const ValueKey('hw-grade-files-stale'), style: theme.textTheme.bodyMedium);
    final files = r.allFiles;
    if (files.isEmpty && r.links.isEmpty) {
      return Text(l10n.hwGradeNothingToOpen, key: const ValueKey('hw-grade-no-files'), style: theme.textTheme.bodyMedium);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in files)
          Row(
            children: [
              const Icon(AppIcons.paperclip, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [f.name ?? f.fileId, if (f.sizeBytes != null) formatBytes(f.sizeBytes!)].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              UButton.quiet(
                key: ValueKey('hw-grade-open-${f.fileId}'),
                compact: true,
                icon: AppIcons.download,
                semanticLabel: f.name,
                onPressed: () => downloadFile(context, ref, fileId: f.fileId, name: f.name ?? '${r.studentNo ?? r.userId}-${f.fileId}'),
                label: Text(l10n.hwGradeOpenFile),
              ),
            ],
          ),
        for (final link in r.links) HwLinkRow(link: link),
      ],
    );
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
      child: SaveShortcut(
        onSave: _busy || local != null ? null : () => _save(fromKeys: true),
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
              if (_handedInAgain) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.hwGradeHandedInAgain,
                    key: const ValueKey('hw-grade-handed-in-again'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_error != null) ErrorBanner(error: _error),
              if (r.resubmittedAfterGrade) ...[
                Text(
                  l10n.hwResubmitted,
                  key: const ValueKey('hw-grade-resubmitted'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              _files(context),
              const SizedBox(height: 16),
              if (max != null)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 160,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _swallowRepeat,
                        child: UTextField(
                          key: const ValueKey('hw-grade-score'),
                          controller: _score,
                          focusNode: _scoreFocus,
                          textInputAction: _hasNext ? TextInputAction.next : TextInputAction.done,
                          onEditingComplete: _enter,
                          enabled: !_busy,
                          autofocus: true,
                          label: l10n.hwScore,
                          suffixText: '/ ${formatScore(max)}',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          error: local != null ? ErrorCodeMapper.field(l10n, local) : ErrorCodeMapper.fieldError(l10n, _error, 'score'),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                    UFieldLabelRoom(
                      label: l10n.hwScore,
                      child: UIconButton(
                        key: const ValueKey('hw-grade-full'),
                        tooltip: l10n.hwGiveFullMarks,
                        onPressed: _busy ? null : () => setState(() => _score.text = formatScore(max)),
                        icon: AppIcons.checkCheck,
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 16),
              UTextField(
                key: const ValueKey('hw-grade-feedback'),
                controller: _feedback,
                focusNode: _feedbackFocus,
                enabled: !_busy,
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
      ),
    );
  }
}
