import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_validation.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_models.dart' show formatScore, parseScore;
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// `/courses/{cid}/assignments/new` and `…/{hid}/edit` (T-HW-01).
class AssignmentEditorPage extends ConsumerWidget {
  const AssignmentEditorPage({super.key, required this.courseId, this.assignmentId});
  final String courseId;

  /// null = new assignment.
  final String? assignmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final id = assignmentId;
    final Widget body;
    Assignment? current;
    if (id == null) {
      body = AssignmentEditor(courseId: courseId);
    } else {
      final list = ref.watch(assignmentsProvider(courseId));
      current = list.value?.where((a) => a.id == id).firstOrNull;
      if (list.hasError && !list.hasValue) {
        // D22: a load failure is an error with a retry, not an empty state.
        body = ErrorView(
          error: list.error!,
          describe: ErrorCodeMapper.describe,
          onRetry: () => ref.invalidate(assignmentsProvider(courseId)),
        );
      } else if (!list.hasValue) {
        body = const ULoading();
      } else if (current == null) {
        body = EmptyView(
          key: const ValueKey('hw-missing'),
          icon: AppIcons.clipboardX,
          kind: EmptyKind.notFound,
          message: l10n.hwMissing,
          hint: l10n.emptyNotFoundHint,
        );
      } else {
        body = AssignmentEditor(courseId: courseId, assignment: current);
      }
    }
    return UPage(title: Text(id == null ? l10n.hwNew : l10n.hwEdit), body: body);
  }
}

/// Title, description, deadline (or none), full marks (or none, T-HW-03), brief attachments; save as draft,
/// publish, or save changes.
/// Saving a closed assignment with a later (or no) deadline reopens it (SDD §11.3 closed → published).
class AssignmentEditor extends ConsumerStatefulWidget {
  const AssignmentEditor({super.key, required this.courseId, this.assignment});
  final String courseId;
  final Assignment? assignment;

  @override
  ConsumerState<AssignmentEditor> createState() => _AssignmentEditorState();
}

class _AssignmentEditorState extends ConsumerState<AssignmentEditor> {
  late final _title = TextEditingController(text: widget.assignment?.title ?? '');
  late final _body = TextEditingController(text: widget.assignment?.body ?? '');
  late bool _hasDue = widget.assignment == null || widget.assignment!.dueAt != null;

  /// Epoch ms when this form opened, so the default deadline stays the same while it is open.
  final int _openedAt = DateTime.now().millisecondsSinceEpoch;
  late int? _dueMs = widget.assignment?.dueAt;
  late bool _scored = widget.assignment?.maxScore != null;
  late final _maxScore = TextEditingController(
    text: widget.assignment?.maxScore == null ? '100' : formatScore(widget.assignment!.maxScore),
  );

  /// Entered by a tap or by Tab: the score is selected, so that typing replaces the 100 that is there.
  late final _maxScoreFocus = FocusNode()..addListener(_onMaxScoreFocus);
  late final List<HwAttachment> _kept = [...?widget.assignment?.attachments];
  final List<UploadController> _uploads = [];
  bool _busy = false;
  Object? _error;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// D51: local errors show from the first submit attempt, then clear as fields are corrected.
  final _validation = UFormValidation();

  /// The revision this form was opened on. The list behind it follows the socket, so `widget.assignment` may move ahead while the
  /// form is open (someone else saved): saving still sends THIS one, and the server answers 409 instead of silently overwriting.
  /// After that answer the page says that saving again overwrites, and only that next save sends the revision the answer named
  /// ([_conflictRev]; a later change is refused again). Any other failure keeps [_baseRev].
  late final int _baseRev = widget.assignment?.rev ?? 0;
  bool _overwrite = false;
  int? _conflictRev;

  /// The form as opened; any difference from it is an unsaved edit (D5).
  late String _baseline;

  @override
  void initState() {
    super.initState();
    _baseline = _snapshot();
  }

  String _snapshot() => jsonEncode([
    _title.text,
    _body.text,
    _hasDue,
    _dueMs,
    _scored,
    _maxScore.text,
    [for (final a in _kept) a.fileId],
    [for (final u in _uploads) u.fileId],
  ]);

  bool get _dirty => _snapshot() != _baseline;

  /// Chosen deadline, else a week from when the form opened at 23:59.
  int get _due => _dueMs ?? _defaultDue(ref.read(courseZoneProvider(widget.courseId)));

  int _defaultDue(CourseZone zone) {
    final d = zone.wall(_openedAt);
    return zone.epoch(DateTime(d.year, d.month, d.day + 7, 23, 59));
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _maxScore.dispose();
    _maxScoreFocus.dispose();
    _validation.dispose();
    for (final u in _uploads) {
      u.dispose();
    }
    super.dispose();
  }

  int get _attachmentCount => _kept.length + _uploads.length;
  bool get _uploading => _uploads.any((u) => u.busy);

  Future<void> _addAttachment() async {
    final f = await pickUploadFile(context, ref);
    if (f == null || !mounted) return;
    final c = UploadController(
      repository: ref.read(uploadRepositoryProvider),
      policy: ref.read(uploadPolicyProvider),
      purpose: UploadPurpose.assignmentBrief,
      courseId: widget.courseId,
    );
    c.addListener(_onUploadChanged);
    setState(() => _uploads.add(c));
    await c.start(f);
  }

  void _onUploadChanged() {
    if (mounted) setState(() {});
  }

  void _removeUpload(UploadController c) {
    setState(() => _uploads.remove(c));
    c
      ..removeListener(_onUploadChanged)
      ..dispose();
  }

  /// Turning grading off on an assignment that already has scores hides them (T-HW-03): confirm first. They stay
  /// stored, so turning it back on brings them back.
  Future<void> _setScored(bool on) async {
    final a = widget.assignment;
    if (on || a == null || a.maxScore == null) {
      setState(() => _scored = on);
      return;
    }
    setState(() => _busy = true);
    var scored = false;
    try {
      scored = await _hasScores(a.id);
    } on Object {
      // Unknown: ask anyway rather than hide scores silently.
      scored = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (scored) {
      final l10n = AppLocalizations.of(context);
      final ok = await confirm(
        context,
        title: l10n.hwUnscoreTitle,
        message: l10n.hwUnscoreMessage,
        confirmLabel: l10n.hwUnscoreConfirm,
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _scored = false);
  }

  Future<bool> _hasScores(String hid) async {
    final repo = ref.read(assignmentsRepositoryProvider);
    String? cursor;
    for (var n = 0; n < 20; n++) {
      final page = await repo.submissions(hid, cursor: cursor);
      if (page.items.any((r) => r.score != null)) return true;
      cursor = page.nextCursor;
      if (cursor == null) return false;
    }
    return false;
  }

  /// Null when valid (or not scored), else a validation key.
  /// After the frame: the tap that enters the field places its cursor in the same event.
  void _onMaxScoreFocus() {
    if (!_maxScoreFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _maxScoreFocus.hasFocus) {
        _maxScore.selection = TextSelection(baseOffset: 0, extentOffset: _maxScore.text.length);
      }
    });
  }

  String? get _maxScoreError {
    if (!_scored) return null;
    final p = parseScore(_maxScore.text);
    if (p.error != null) return p.error;
    if (p.value == null || p.value! <= 0) return 'hw.validation.maxScoreRange';
    return null;
  }

  AssignmentDraft get _draft => AssignmentDraft(
    maxScore: _scored ? parseScore(_maxScore.text).value : null,
    title: _title.text,
    body: _body.text,
    dueAt: _hasDue ? _due : null,
    attachmentIds: [
      for (final a in _kept) a.fileId,
      for (final u in _uploads)
        if (u.fileId != null) u.fileId!,
    ],
  );

  /// [publish]: create as published / publish a draft. Otherwise create a draft or keep the status.
  Future<void> _save({required bool publish}) async {
    // D51: validate on submit (title, full marks); errors then clear as fields are corrected.
    if (!_validation.attempt(_title.text.trim().isNotEmpty && _maxScoreError == null)) {
      setState(() {});
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(assignmentsRepositoryProvider);
    final a = widget.assignment;
    final draft = _draft;
    try {
      if (a == null) {
        await repo.create(widget.courseId, draft, publish: publish, idempotencyKey: _createKey.value);
        _createKey.rotate();
      } else {
        final stored = a.storedStatus ?? a.status;
        final reopens =
            a.status == 'closed' && stored != 'draft' && (draft.dueAt == null || draft.dueAt! > DateTime.now().millisecondsSinceEpoch);
        final rev = _overwrite ? (_conflictRev ?? a.rev ?? 0) : _baseRev;
        await repo.update(a.id, rev: rev, draft: draft, status: publish || reopens ? 'published' : null);
      }
      container.invalidate(assignmentsProvider(widget.courseId));
      if (mounted) context.pop();
    } on Object catch (e) {
      if (!mounted) return;
      final conflict = a != null && e is AppError && e.code == 'common.errConflict';
      final current = conflict ? e.extra['current_rev'] : null;
      setState(() {
        _error = e;
        _overwrite = conflict;
        _conflictRev = current is num ? current.toInt() : null;
      });
      // Stale rev (409): pick up the server copy's rev for the next attempt.
      ref.invalidate(assignmentsProvider(widget.courseId));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Backend limit on brief attachments (ASSIGNMENT_ATTACH_MAX).
    final hwMaxAttachments = ref.watch(appConfigProvider).assignmentAttachMax;
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final nowWall = zone.wall(nowMs);
    final due = _dueMs ?? _defaultDue(zone);
    final a = widget.assignment;
    final isDraft = a == null || (a.storedStatus ?? a.status) == 'draft';
    final maxError = _maxScoreError;
    // D51: an invalid field no longer disables saving; the submit attempt shows its error.
    final enabled = !_busy && !_uploading;
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: Listenable.merge([_title, _body, _maxScore]),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16).clearOfBottom(context),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (a != null && (a.rev ?? 0) > _baseRev && !_overwrite)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        l10n.hwEditedElsewhere,
                        key: const ValueKey('hw-edited-elsewhere'),
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                      ),
                    ),
                  ),
                UTextField(
                  key: const ValueKey('hw-title'),
                  controller: _title,
                  enabled: !_busy,
                  maxLength: 200,
                  boxed: true,
                  required: true,
                  label: l10n.hwTitle,
                  error:
                      _validation.show(_title.text.trim().isEmpty ? l10n.formRequired : null) ??
                      ErrorCodeMapper.fieldError(l10n, _error, 'title'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                UTextField(
                  key: const ValueKey('hw-body'),
                  controller: _body,
                  enabled: !_busy,
                  minLines: 3,
                  maxLines: 10,
                  maxLength: 10000,
                  boxed: true,
                  label: l10n.hwBody,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'body'),
                ),
                USwitchRow(
                  key: const ValueKey('hw-has-due'),
                  padding: EdgeInsets.zero,
                  title: Text(l10n.hwHasDue),
                  subtitle: _hasDue ? null : Text(l10n.hwNoDue),
                  value: _hasDue,
                  onChanged: _busy ? null : (v) => setState(() => _hasDue = v),
                ),
                if (_hasDue)
                  // D51: the shared date-time trigger (UDateTimeField), not a one-off row.
                  UDateTimeField(
                    key: const ValueKey('hw-due-field'),
                    value: zone.wall(due),
                    valueText: zone.dateTime(due),
                    helper: zone.note(l10n, due),
                    label: l10n.hwDue,
                    boxed: true,
                    firstDate: DateTime(nowWall.year, nowWall.month, nowWall.day - 365),
                    lastDate: DateTime(nowWall.year, nowWall.month, nowWall.day + 365 * 2),
                    onChanged: _busy ? null : (v) => setState(() => _dueMs = zone.epoch(v)),
                  ),
                if (_hasDue && due < nowMs)
                  Text(
                    l10n.hwDueInPast,
                    key: const ValueKey('hw-due-past'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                USwitchRow(
                  key: const ValueKey('hw-scored'),
                  padding: EdgeInsets.zero,
                  title: Text(l10n.hwScored),
                  subtitle: Text(l10n.hwScoredHint),
                  value: _scored,
                  onChanged: _busy ? null : _setScored,
                ),
                if (_scored)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SizedBox(
                      width: 200,
                      child: UTextField(
                        key: const ValueKey('hw-max-score'),
                        controller: _maxScore,
                        focusNode: _maxScoreFocus,
                        enabled: !_busy,
                        boxed: true,
                        required: true,
                        label: l10n.hwMaxScore,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        error:
                            _validation.show(maxError == null ? null : ErrorCodeMapper.field(l10n, maxError)) ??
                            ErrorCodeMapper.fieldError(l10n, _error, 'max_score'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                const RuleDivider(height: 32),
                UTextAction(
                  text: Text(l10n.hwAttachments, style: theme.textTheme.titleMedium),
                  action: UButton.quiet(
                    key: const ValueKey('hw-add-attachment'),
                    onPressed: !_busy && _attachmentCount < hwMaxAttachments ? _addAttachment : null,
                    icon: AppIcons.paperclip,
                    label: Text(l10n.hwAddAttachment),
                  ),
                ),
                Text(l10n.hwAttachmentsHint(hwMaxAttachments), style: theme.textTheme.bodyMedium),
                const SizedBox(height: 8),
                for (final f in _kept)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: UObjectRow(
                      key: ValueKey('hw-kept-${f.fileId}'),
                      dense: true,
                      leading: const Icon(AppIcons.file),
                      title: Text(f.displayName),
                      trailing: UIconButton(
                        key: ValueKey('hw-kept-remove-${f.fileId}'),
                        tooltip: l10n.uploadRemove,
                        onPressed: _busy ? null : () => setState(() => _kept.remove(f)),
                        icon: AppIcons.trash2,
                      ),
                    ),
                  ),
                for (final u in _uploads)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: UploadTile(controller: u, onRemove: _busy ? null : () => _removeUpload(u)),
                  ),
                const SizedBox(height: 16),
                ErrorBanner(error: _error),
                if (_overwrite)
                  Text(
                    l10n.hwSaveOverwrites,
                    key: const ValueKey('hw-save-overwrites'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                  ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (a == null)
                      UButton.secondary(
                        key: const ValueKey('hw-save-draft'),
                        onPressed: enabled ? () => _save(publish: false) : null,
                        label: Text(l10n.hwSaveDraft),
                      )
                    else
                      UButton(
                        key: const ValueKey('hw-save'),
                        variant: isDraft ? UButtonVariant.secondary : UButtonVariant.primary,
                        onPressed: enabled ? () => _save(publish: false) : null,
                        label: Text(l10n.save),
                      ),
                    if (isDraft)
                      UButton(
                        key: const ValueKey('hw-save-publish'),
                        onPressed: enabled ? () => _save(publish: true) : null,
                        label: Text(l10n.hwPublish),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
