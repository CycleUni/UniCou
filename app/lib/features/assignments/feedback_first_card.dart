import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_models.dart' show formatScore;
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// Feedback first (P1-26, SDD §22.61): a graded student reads the feedback, picks one line of it to work on and says how
/// (or uploads one revised file, when the teacher allows it); only then is the score shown. The score also shows by
/// itself once the deadline passes, or when the teacher releases scores.
class FeedbackFirstCard extends ConsumerStatefulWidget {
  const FeedbackFirstCard({super.key, required this.courseId, required this.assignment});
  final String courseId;
  final Assignment assignment;

  /// The response note, in Unicode code points, as the server counts it.
  static const noteMin = 20;
  static const noteMax = 200;

  @override
  ConsumerState<FeedbackFirstCard> createState() => _FeedbackFirstCardState();
}

class _FeedbackFirstCardState extends ConsumerState<FeedbackFirstCard> {
  late final UploadController _upload = UploadController(
    repository: ref.read(uploadRepositoryProvider),
    policy: ref.read(uploadPolicyProvider),
    purpose: UploadPurpose.assignmentSubmission,
    courseId: widget.courseId,
  );
  final _note = TextEditingController();
  RevealView? _view;
  int? _point;
  String? _revisionId;
  bool _busy = false;
  Object? _error;

  static const _stale = {'hw.errRevealClosed', 'hw.errRevealResponded', 'hw.errRevealOff'};

  @override
  void dispose() {
    _upload.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _run(Future<RevealView> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final v = await f();
      if (!mounted) return;
      setState(() => _view = v);
      // The list's grade follows once the score may be seen.
      if (v.revealed) ref.invalidate(assignmentsProvider(widget.courseId));
    } on AppError catch (e) {
      if (!mounted) return;
      if (_stale.contains(e.code)) {
        // What the card shows is out of date (the deadline passed, an answer was sent from elsewhere, or the teacher
        // switched it off): refresh rather than leave a form that can only be refused again.
        ref.invalidate(assignmentsProvider(widget.courseId));
        if (e.code != 'hw.errRevealOff') {
          try {
            final v = await ref.read(assignmentsRepositoryProvider).openFeedback(widget.assignment.id);
            if (mounted) setState(() => _view = v);
            return;
          } on Object catch (e2) {
            if (mounted) setState(() => _error = e2);
            return;
          }
        }
      }
      setState(() => _error = e);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revise() async {
    final f = await pickUploadFile(context, ref);
    if (f == null || !mounted) return;
    setState(() => _revisionId = null);
    final id = await _upload.start(f);
    if (id != null && mounted) setState(() => _revisionId = id);
  }

  bool get _ready {
    if (_point == null || _busy || _upload.busy) return false;
    final n = _note.text.trim().runes.length;
    if (n > FeedbackFirstCard.noteMax) return false;
    return _revisionId != null || n >= FeedbackFirstCard.noteMin;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final gate = widget.assignment.feedbackFirst!;
    final v = _view;
    return UCard(
      key: const ValueKey('hw-ff-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (v == null) ...[
              Text(l10n.hwFfLocked(zone.text(l10n, gate.until)), style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: UButton(
                  key: const ValueKey('hw-ff-open'),
                  onPressed: _busy ? null : () => _run(() => ref.read(assignmentsRepositoryProvider).openFeedback(widget.assignment.id)),
                  icon: AppIcons.messageSquareText,
                  label: Text(l10n.hwFfOpen),
                ),
              ),
            ] else if (v.revealed) ...[
              if (v.maxScore != null)
                Text(
                  v.score == null ? l10n.hwNotGraded : l10n.hwScoreOf(formatScore(v.score), formatScore(v.maxScore!)),
                  key: const ValueKey('hw-ff-score'),
                  style: theme.textTheme.headlineSmall?.numerals,
                ),
              if (v.feedback.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(l10n.hwFeedback, style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                USelectableText(v.feedback),
              ],
              if (v.response != null) ...[
                const SizedBox(height: 8),
                Text(l10n.hwFfPoint(v.response!.point), style: theme.textTheme.bodyMedium),
              ],
            ] else ...[
              Text(l10n.hwFfPick, style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              for (var i = 0; i < v.points.length; i++)
                UCheckRow(
                  key: ValueKey('hw-ff-point-$i'),
                  title: Text(v.points[i]),
                  value: _point == i,
                  padding: EdgeInsets.zero,
                  onChanged: _busy ? null : (_) => setState(() => _point = i),
                ),
              const SizedBox(height: 12),
              UTextField(
                key: const ValueKey('hw-ff-note'),
                controller: _note,
                label: v.allowRevision ? l10n.hwFfNoteOptional : l10n.hwFfNote,
                maxLines: 4,
                minLines: 2,
                maxLength: FeedbackFirstCard.noteMax,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
              ),
              if (v.allowRevision) ...[
                const SizedBox(height: 8),
                UploadTile(
                  controller: _upload,
                  onRetry: () async {
                    final id = await _upload.retry();
                    if (id != null && mounted) setState(() => _revisionId = id);
                  },
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ListenableBuilder(
                    listenable: _upload,
                    builder: (context, _) => UButton.secondary(
                      key: const ValueKey('hw-ff-revise'),
                      onPressed: _busy || _upload.busy ? null : _revise,
                      icon: AppIcons.fileUp,
                      label: Text(l10n.hwFfRevise),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(l10n.hwFfReviseHint, style: theme.textTheme.bodyMedium),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ListenableBuilder(
                  listenable: _upload,
                  builder: (context, _) => UButton(
                    key: const ValueKey('hw-ff-submit'),
                    onPressed: _ready
                        ? () => _run(
                            () => ref
                                .read(assignmentsRepositoryProvider)
                                .respondToFeedback(widget.assignment.id, point: v.points[_point!], note: _note.text, fileId: _revisionId),
                          )
                        : null,
                    icon: AppIcons.send,
                    label: Text(l10n.hwFfSubmit),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(l10n.hwFfOnce(zone.text(l10n, v.until)), style: theme.textTheme.bodyMedium),
            ],
            if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
          ],
        ),
      ),
    );
  }
}
