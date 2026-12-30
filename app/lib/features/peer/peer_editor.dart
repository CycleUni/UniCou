import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/duration_field.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../courses/courses_repository.dart';
import 'peer_models.dart';
import 'peer_repository.dart';

/// One criterion being edited.
class _CriterionEdit {
  _CriterionEdit([PeerCriterion? c])
    : name = TextEditingController(text: c?.name ?? ''),
      descriptions = TextEditingController(text: (c?.descriptions ?? const []).join('\n')),
      maxScore = c?.maxScore ?? peerScoreDefault,
      rating = c?.ratingEnabled ?? true,
      comment = c?.commentEnabled ?? true;

  final TextEditingController name;

  /// One description per line; line 1 describes score 1.
  final TextEditingController descriptions;
  int maxScore;
  bool rating;
  bool comment;
  final Key key = UniqueKey();

  List<String>? get _lines {
    final lines = descriptions.text.split('\n');
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    return lines.isEmpty ? null : [for (final l in lines) l.trim()];
  }

  PeerCriterion toCriterion() => PeerCriterion(
    name: name.text,
    maxScore: maxScore,
    descriptions: rating ? _lines : null,
    ratingEnabled: rating,
    commentEnabled: comment,
  );

  void dispose() {
    name.dispose();
    descriptions.dispose();
  }
}

/// T-PEER-01/02 editor: inter- or intra-group mode, 1…20 criteria each with a name, a 1…[peerScoreMax]
/// scale (D-01), optional per-score descriptions and rating / comment switches; anonymity, revising,
/// time limit, title and folder. Criteria and mode freeze once played; after that only title and folder
/// (and, while ready again after a reset, the other settings) change.
class PeerEditor extends ConsumerStatefulWidget {
  const PeerEditor({super.key, required this.courseId, this.activity, required this.onSaved, this.head, this.header, this.onDirtyChanged});

  final String courseId;

  /// null = new peer review.
  final Activity? activity;
  final ValueChanged<Activity> onSaved;

  /// The activity's actions above everything; they scroll with the form.
  final Widget? head;

  /// Shown above the form (the kind picker of a new activity).
  final Widget? header;

  /// Told whenever "has unsaved edits" flips, so switching the kind of a new activity (which
  /// unmounts this form without a pop) can ask first.
  final ValueChanged<bool>? onDirtyChanged;

  @override
  ConsumerState<PeerEditor> createState() => _PeerEditorState();
}

class _PeerEditorState extends ConsumerState<PeerEditor> {
  final _title = TextEditingController();
  final List<_CriterionEdit> _criteria = [];
  String _mode = 'inter';
  String? _folderId;
  bool _anonymous = false;
  bool _allowRevise = false;
  int? _durationSec;
  int _rev = 0;
  int _formGen = 0;
  bool _busy = false;
  Object? _error;
  Activity? _saved;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// The form as last loaded or saved; any difference from it is an unsaved edit (D5).
  String _baseline = '';
  bool _reportedDirty = false;

  @override
  void initState() {
    super.initState();
    _load(widget.activity);
  }

  void _load(Activity? a) {
    _formGen++;
    _saved = a;
    _title.text = a?.title ?? '';
    _mode = a?.peer?.mode ?? 'inter';
    for (final c in _criteria) {
      c.dispose();
    }
    final existing = a?.peer?.criteria ?? const <PeerCriterion>[];
    _criteria
      ..clear()
      ..addAll(existing.isEmpty ? [_CriterionEdit()] : [for (final c in existing) _CriterionEdit(c)]);
    _folderId = a?.folderId;
    _anonymous = a?.anonymous ?? false;
    _allowRevise = a?.allowRevise ?? false;
    _durationSec = a?.durationSec;
    _rev = a?.rev ?? 0;
    _baseline = _snapshot();
  }

  String _snapshot() => jsonEncode(_draft('draft').toJson());

  bool get _dirty => _snapshot() != _baseline;

  /// Every text the form edits; the guard below rebuilds on any of them.
  Listenable get _edits => Listenable.merge([
    _title,
    for (final c in _criteria) ...[c.name, c.descriptions],
  ]);

  @override
  void dispose() {
    _title.dispose();
    for (final c in _criteria) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _contentEditable => _saved?.contentEditable ?? true;

  /// Mode and criteria: only while never played (the backend answers live.errNotEditable after).
  bool get _peerEditable {
    final a = _saved;
    return a == null || (a.contentEditable && a.runNo <= 1 && a.openedAt == null);
  }

  PeerDraft _draft(String status) => PeerDraft(
    peer: PeerSettings(mode: _mode, criteria: [for (final c in _criteria) c.toCriterion()]),
    title: _title.text,
    folderId: _folderId,
    status: status,
    anonymous: _anonymous,
    allowRevise: _allowRevise,
    durationSec: _durationSec,
  );

  Future<Activity> _send(PeerRepository repo, Activity? saved, int rev, PeerDraft draft) => saved == null
      ? repo.create(widget.courseId, draft, idempotencyKey: _createKey.value)
      : repo.update(saved.id, rev: rev, draft: draft, content: saved.contentEditable, withPeer: _peerEditable);

  Future<void> _save(String status) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(peerRepositoryProvider);
    final draft = _draft(status);
    try {
      final result = await _send(repo, _saved, _rev, draft);
      _createKey.rotate();
      if (!mounted) return;
      setState(() => _load(result));
      widget.onSaved(result);
    } on AppError catch (e) {
      if (!mounted) return;
      if (e.code == 'common.errConflict' && _saved != null) {
        setState(() => _busy = false);
        await _resolveConflict(draft);
      } else {
        setState(() => _error = e);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolveConflict(PeerDraft draft) async {
    final l10n = AppLocalizations.of(context);
    final choice = await showUDialog<String>(
      context: context,
      builder: (context) => UDialog(
        title: Text(l10n.actConflictTitle),
        content: Text(l10n.actConflictMessage),
        actions: [
          UButton.quiet(
            key: const ValueKey('conflict-reload'),
            onPressed: () => Navigator.of(context).pop('reload'),
            label: Text(l10n.reload),
          ),
          UButton(
            key: const ValueKey('conflict-overwrite'),
            onPressed: () => Navigator.of(context).pop('overwrite'),
            label: Text(l10n.actConflictOverwrite),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final current = await ref.read(activitiesRepositoryProvider).get(_saved!.id);
      if (choice == 'reload') {
        if (mounted) setState(() => _load(current));
        widget.onSaved(current);
        return;
      }
      final result = await _send(ref.read(peerRepositoryProvider), current, current.rev, draft);
      if (!mounted) return;
      setState(() => _load(result));
      widget.onSaved(result);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// First field message under `peer.criteria.{i}.`.
  String? _criterionError(AppLocalizations l10n, int i, [String? field]) {
    final e = _error;
    if (e is! AppError) return null;
    for (final f in e.fields.entries) {
      if (field == null ? f.key.startsWith('peer.criteria.$i.') : f.key == 'peer.criteria.$i.$field') {
        return ErrorCodeMapper.field(l10n, f.value);
      }
    }
    return null;
  }

  Widget _criterionCard(BuildContext context, int i, bool editable) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = _criteria[i];
    final scores = {for (var n = 1; n <= peerScoreMax; n++) n, c.maxScore}.toList()..sort();
    final other = _criterionError(l10n, i);
    return UObjectCard(
      key: ValueKey('peer-criterion-$i'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        key: c.key,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(l10n.peerCriterionNo(i + 1), style: theme.textTheme.titleSmall)),
              UIconButton(
                key: ValueKey('peer-criterion-del-$i'),
                tooltip: l10n.peerRemoveCriterion,
                onPressed: editable && _criteria.length > 1 ? () => setState(() => _criteria.removeAt(i).dispose()) : null,
                icon: AppIcons.trash2,
              ),
            ],
          ),
          UTextField(
            key: ValueKey('peer-criterion-name-$i'),
            controller: c.name,
            enabled: editable,
            maxLength: peerCriterionNameMax,
            label: l10n.peerCriterionName,
            error: _criterionError(l10n, i, 'name'),
          ),
          USwitchRow(
            key: ValueKey('peer-rating-$i'),
            padding: EdgeInsets.zero,
            title: Text(l10n.peerRatingEnabled),
            value: c.rating,
            onChanged: editable ? (v) => setState(() => c.rating = v) : null,
          ),
          if (c.rating) ...[
            USelect<int>(
              key: ValueKey('peer-max-$i'),
              value: c.maxScore,
              label: l10n.peerMaxScore,
              error: _criterionError(l10n, i, 'max_score'),
              options: [for (final n in scores) USelectOption(n, '$n')],
              onChanged: editable ? (v) => setState(() => c.maxScore = v) : null,
            ),
            const SizedBox(height: 8),
            UTextField(
              key: ValueKey('peer-descriptions-$i'),
              controller: c.descriptions,
              enabled: editable,
              minLines: 2,
              maxLines: 6,
              label: l10n.peerDescriptions,
              helper: l10n.peerDescriptionsHint,
              helperMaxLines: 2,
              boxed: true,
              error: _criterionError(l10n, i, 'descriptions'),
            ),
          ],
          USwitchRow(
            key: ValueKey('peer-comment-$i'),
            padding: EdgeInsets.zero,
            title: Text(l10n.peerCommentEnabled),
            value: c.comment,
            onChanged: editable ? (v) => setState(() => c.comment = v) : null,
          ),
          if (other != null && _criterionError(l10n, i, 'name') == null)
            Text(
              other,
              key: ValueKey('peer-criterion-error-$i'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editable = _contentEditable && !_busy;
    final peerEditable = _peerEditable && !_busy;
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const [];
    final listError =
        ErrorCodeMapper.fieldError(l10n, _error, 'peer.criteria') ??
        ErrorCodeMapper.fieldError(l10n, _error, 'peer') ??
        ErrorCodeMapper.fieldError(l10n, _error, 'peer.mode');
    // Edits not saved yet: leaving by back asks first, and the kind picker is told (D5).
    return ListenableBuilder(
      listenable: _edits,
      builder: (context, _) {
        final dirty = _dirty;
        if (dirty != _reportedDirty) {
          _reportedDirty = dirty;
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDirtyChanged?.call(dirty));
        }
        return UnsavedGuard(
          isDirty: () => _dirty,
          child: SingleChildScrollView(
            padding: EdgeInsets.zero.clearOfBottom(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?widget.head,
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        key: ValueKey('peer-form-$_formGen'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!_peerEditable)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(l10n.actLockedNotice, key: const ValueKey('act-locked'), style: theme.textTheme.bodyMedium),
                            ),
                          if (widget.header != null) ...[widget.header!, const SizedBox(height: 16)],
                          Text(l10n.peerMode, style: theme.textTheme.labelLarge),
                          const SizedBox(height: 8),
                          USegmented<String>(
                            key: const ValueKey('peer-mode'),
                            expand: true,
                            segments: [
                              USegment(value: 'inter', icon: AppIcons.presentation, label: l10n.peerModeInter),
                              USegment(value: 'intra', icon: AppIcons.users, label: l10n.peerModeIntra),
                            ],
                            selected: _mode,
                            onChanged: peerEditable ? (v) => setState(() => _mode = v) : null,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_mode == 'intra' ? l10n.peerModeIntraHint : l10n.peerModeInterHint} ${l10n.peerNeedsGroups}',
                            key: const ValueKey('peer-mode-hint'),
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 16),
                          Text(l10n.peerCriteria, style: theme.textTheme.labelLarge),
                          const SizedBox(height: 8),
                          if (listError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                listError,
                                key: const ValueKey('peer-criteria-error'),
                                style: TextStyle(color: theme.colorScheme.error),
                              ),
                            ),
                          for (var i = 0; i < _criteria.length; i++) _criterionCard(context, i, peerEditable),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: UButton.secondary(
                              key: const ValueKey('peer-criterion-add'),
                              onPressed: peerEditable && _criteria.length < peerCriteriaMax
                                  ? () => setState(() => _criteria.add(_CriterionEdit()))
                                  : null,
                              icon: AppIcons.plus,
                              label: Text(l10n.peerAddCriterion),
                            ),
                          ),
                          const SizedBox(height: 24),
                          USwitchRow(
                            key: const ValueKey('act-anonymous'),
                            padding: EdgeInsets.zero,
                            title: Text(l10n.actAnonymous),
                            subtitle: Text(l10n.peerAnonymousHint),
                            value: _anonymous,
                            onChanged: editable ? (v) => setState(() => _anonymous = v) : null,
                          ),
                          USwitchRow(
                            key: const ValueKey('act-allow-revise'),
                            padding: EdgeInsets.zero,
                            title: Text(l10n.actAllowRevise),
                            value: _allowRevise,
                            onChanged: editable ? (v) => setState(() => _allowRevise = v) : null,
                          ),
                          const SizedBox(height: 8),
                          DurationField(
                            id: 'act-duration',
                            label: l10n.actDuration,
                            valueSec: _durationSec,
                            errorText: ErrorCodeMapper.fieldError(l10n, _error, 'duration_sec'),
                            onChanged: editable ? (v) => setState(() => _durationSec = v) : null,
                          ),
                          const SizedBox(height: 16),
                          UTextField(
                            key: const ValueKey('act-title'),
                            controller: _title,
                            enabled: !_busy,
                            maxLength: 200,
                            label: l10n.actTitle,
                          ),
                          USelect<String?>(
                            key: const ValueKey('act-folder'),
                            value: folders.any((f) => f.id == _folderId) ? _folderId : null,
                            label: l10n.actFolder,
                            error: ErrorCodeMapper.fieldError(l10n, _error, 'folder_id'),
                            options: [USelectOption(null, l10n.actFolderAuto), for (final f in folders) USelectOption(f.id, f.name)],
                            onChanged: _busy ? null : (v) => setState(() => _folderId = v),
                          ),
                          const SizedBox(height: 8),
                          ErrorBanner(error: _error),
                          const SizedBox(height: 16),
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (_contentEditable && (_saved == null || _saved!.status == 'draft'))
                                UButton.secondary(
                                  key: const ValueKey('act-save-draft'),
                                  onPressed: _busy ? null : () => _save('draft'),
                                  label: Text(l10n.actSaveDraft),
                                ),
                              SubmitButton(key: const ValueKey('act-save'), label: l10n.save, busy: _busy, onPressed: () => _save('ready')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
