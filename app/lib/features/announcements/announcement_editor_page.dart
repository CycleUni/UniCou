import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_validation.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_controller.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/uploads/upload_tile.dart';
import '../../shared/widgets/async_view.dart';
import 'announcement_detail.dart';
import 'announcement_models.dart';
import 'announcements_repository.dart';

/// `/courses/{cid}/announcements/new` and `…/{nid}/edit` (T-FBK-01). Pops `true` once saved.
class AnnouncementEditorPage extends ConsumerWidget {
  const AnnouncementEditorPage({super.key, required this.courseId, this.announcementId});
  final String courseId;

  /// null = new announcement.
  final String? announcementId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final id = announcementId;
    return UPage(
      title: Text(id == null ? l10n.annNew : l10n.annEdit),
      body: id == null
          ? AnnouncementEditor(courseId: courseId)
          : AsyncView<Announcement>(
              value: ref.watch(announcementProvider(id)),
              onRetry: () => ref.invalidate(announcementProvider(id)),
              describeError: ErrorCodeMapper.describe,
              data: (a) => AnnouncementEditor(key: ValueKey('ann-editor-${a.id}'), courseId: courseId, announcement: a),
            ),
    );
  }
}

/// Title, body, up to [annMaxAttachments] PDF / image attachments (`announcement` uploads). Editing
/// sends the loaded `rev`; on 409 the teacher picks between the newer server copy and their own version.
class AnnouncementEditor extends ConsumerStatefulWidget {
  const AnnouncementEditor({super.key, required this.courseId, this.announcement});
  final String courseId;
  final Announcement? announcement;

  @override
  ConsumerState<AnnouncementEditor> createState() => _AnnouncementEditorState();
}

enum _ConflictChoice { reload, overwrite }

class _AnnouncementEditorState extends ConsumerState<AnnouncementEditor> {
  late final _title = TextEditingController(text: widget.announcement?.title ?? '');
  late final _body = TextEditingController(text: widget.announcement?.body ?? '');
  late final List<AnnAttachment> _kept = [...?widget.announcement?.attachments];
  late int _rev = widget.announcement?.rev ?? 0;
  final List<UploadController> _uploads = [];
  bool _busy = false;
  Object? _error;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// The form as opened (or as last reloaded after a conflict); any difference is an unsaved edit (D5).
  late String _baseline;

  /// D51: local errors show from the first submit attempt, then clear as fields are corrected.
  final _validation = UFormValidation();

  /// D52: a draft restored from this device is showing (the note offers to discard it).
  bool _draftRestored = false;

  String? get _userId => switch (ref.read(authStateProvider)) {
    SignedIn(:final userId) => userId,
    _ => null,
  };

  /// D52 local draft key: scoped per user, course and announcement (new announcements share the `new` slot).
  StoreKey? _draftKey() {
    final uid = _userId;
    if (uid == null || uid.isEmpty) return null;
    return StoreKey.user(uid, 'ann_draft.${widget.courseId}.${widget.announcement?.id ?? 'new'}');
  }

  String get _legacyDraftKey => 'uc_ann_draft_${widget.courseId}_${widget.announcement?.id ?? 'new'}';

  @override
  void initState() {
    super.initState();
    _baseline = _snapshot();
    unawaited(_restoreDraft());
  }

  Future<void> _restoreDraft() async {
    try {
      final key = _draftKey();
      if (key == null) return;
      final raw = await ref.read(localStoreProvider).getString(key);
      if (raw == null || !mounted) return;
      final j = jsonDecode(raw);
      if (j is! Map) return;
      final title = j['title'] as String? ?? '';
      final body = j['body'] as String? ?? '';
      if (title == _title.text && body == _body.text) return;
      setState(() {
        _title.text = title;
        _body.text = body;
        _draftRestored = true;
      });
    } on Object {
      // A broken or blocked local draft never blocks the editor.
    }
  }

  Future<void> _saveDraft() async {
    final toast = UToaster.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      final key = _draftKey();
      if (key == null) return;
      final store = ref.read(localStoreProvider);
      await store.setString(key, jsonEncode({'title': _title.text, 'body': _body.text, 'saved_at': DateTime.now().millisecondsSinceEpoch}));
      await store.dropLegacy(_legacyDraftKey);
      if (!mounted) return;
      // Attachments are not part of a draft: with any changed, leaving still asks.
      if (_filesOf(_snapshot()) == _filesOf(_baseline)) setState(() => _baseline = _snapshot());
      toast.show(l10n.annDraftSaved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _discardDraft() async {
    try {
      final store = ref.read(localStoreProvider);
      final key = _draftKey();
      if (key != null) await store.remove(key);
      await store.dropLegacy(_legacyDraftKey);
    } on Object {
      // Nothing to discard if storage is blocked.
    }
    if (!mounted) return;
    // Back to the announcement as it is (empty for a new one).
    setState(() {
      _title.text = widget.announcement?.title ?? '';
      _body.text = widget.announcement?.body ?? '';
      _draftRestored = false;
      if (_filesOf(_snapshot()) == _filesOf(_baseline)) _baseline = _snapshot();
    });
  }

  String _snapshot() => jsonEncode([
    _title.text,
    _body.text,
    [for (final a in _kept) a.fileId],
    [for (final u in _uploads) u.fileId],
  ]);

  bool get _dirty => _snapshot() != _baseline;

  static String _filesOf(String snapshot) => jsonEncode((jsonDecode(snapshot) as List).sublist(2));

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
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
      purpose: UploadPurpose.announcement,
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

  AnnouncementDraft get _draft => AnnouncementDraft(
    title: _title.text,
    body: _body.text,
    attachmentIds: [
      for (final a in _kept) a.fileId,
      for (final u in _uploads)
        if (u.fileId != null) u.fileId!,
    ],
  );

  Future<void> _save() async {
    // D51: validate on submit; the title error then clears as it is typed.
    if (!_validation.attempt(_title.text.trim().isNotEmpty)) {
      setState(() {});
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(announcementsRepositoryProvider);
    final a = widget.announcement;
    try {
      if (a == null) {
        await repo.create(widget.courseId, _draft, idempotencyKey: _createKey.value);
        _createKey.rotate();
      } else {
        await repo.update(a.id, rev: _rev, draft: _draft);
        container.invalidate(announcementProvider(a.id));
      }
      // D52: saved on the server, so the local draft has served its purpose.
      unawaited(_discardDraft());
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      toast.show(a == null ? l10n.annPosted : l10n.annSaved);
      context.pop(true);
    } on AppError catch (e) {
      if (!mounted) return;
      if (e.code == 'common.errConflict' && a != null) {
        await _conflict(a.id);
      } else {
        setState(() => _error = e);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Someone else saved first: load their copy, then reload it into the form or overwrite it with ours.
  Future<void> _conflict(String nid) async {
    final l10n = AppLocalizations.of(context);
    final Announcement latest;
    try {
      latest = await ref.read(announcementsRepositoryProvider).get(nid);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
      return;
    }
    if (!mounted) return;
    final choice = await showUDialog<_ConflictChoice>(
      context: context,
      builder: (context) => UDialog(
        title: Text(l10n.annConflictTitle),
        content: Text(l10n.annConflictMessage),
        actions: [
          UButton.quiet(
            key: const ValueKey('ann-conflict-reload'),
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.reload),
            label: Text(l10n.reload),
          ),
          UButton(
            key: const ValueKey('ann-conflict-overwrite'),
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.overwrite),
            label: Text(l10n.annConflictOverwrite),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _rev = latest.rev ?? _rev);
    switch (choice) {
      case _ConflictChoice.reload:
        setState(() {
          _title.text = latest.title;
          _body.text = latest.body;
          _kept
            ..clear()
            ..addAll(latest.attachments);
          for (final u in _uploads) {
            u
              ..removeListener(_onUploadChanged)
              ..dispose();
          }
          _uploads.clear();
          _baseline = _snapshot();
        });
      case _ConflictChoice.overwrite:
        setState(() => _busy = false);
        await _save();
      case null:
        setState(() => _error = const AppError(code: 'common.errConflict'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final enabled = !_busy && !_uploading && _uploads.every((u) => u.fileId != null);
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: Listenable.merge([_title, _body]),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_draftRestored)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text(l10n.annDraftRestored, key: const ValueKey('ann-draft-restored'))),
                        UButton.quiet(
                          key: const ValueKey('ann-draft-discard'),
                          onPressed: _busy ? null : _discardDraft,
                          label: Text(l10n.annDiscardDraft),
                        ),
                      ],
                    ),
                  ),
                UTextField(
                  key: const ValueKey('ann-title'),
                  controller: _title,
                  enabled: !_busy,
                  maxLength: annTitleMax,
                  boxed: true,
                  required: true,
                  label: l10n.annFieldTitle,
                  error:
                      _validation.show(_title.text.trim().isEmpty ? l10n.formRequired : null) ??
                      ErrorCodeMapper.fieldError(l10n, _error, 'title'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                UTextField(
                  key: const ValueKey('ann-body'),
                  controller: _body,
                  enabled: !_busy,
                  minLines: 4,
                  maxLines: 12,
                  maxLength: annBodyMax,
                  boxed: true,
                  label: l10n.annFieldBody,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'body'),
                ),
                const RuleDivider(height: 32),
                UTextAction(
                  text: Text(l10n.annAttachments, style: theme.textTheme.titleMedium),
                  action: UButton.quiet(
                    key: const ValueKey('ann-add-attachment'),
                    onPressed: !_busy && _attachmentCount < annMaxAttachments ? _addAttachment : null,
                    icon: AppIcons.paperclip,
                    label: Text(l10n.annAddAttachment),
                  ),
                ),
                Text(l10n.annAttachmentsHint(annMaxAttachments), style: theme.textTheme.bodyMedium),
                const SizedBox(height: 8),
                for (final f in _kept)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: UObjectRow(
                      key: ValueKey('ann-kept-${f.fileId}'),
                      dense: true,
                      leading: Icon(f.isImage ? AppIcons.image : AppIcons.fileText),
                      title: Text(f.displayName),
                      trailing: UIconButton(
                        key: ValueKey('ann-kept-remove-${f.fileId}'),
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
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    // D52: local draft only (title and body on this device); no backend draft yet.
                    UButton.secondary(
                      key: const ValueKey('ann-save-draft'),
                      onPressed: _busy ? null : _saveDraft,
                      label: Text(l10n.hwSaveDraft),
                    ),
                    UButton(
                      key: const ValueKey('ann-save'),
                      onPressed: enabled ? _save : null,
                      label: Text(widget.announcement == null ? l10n.annPost : l10n.save),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(l10n.annDraftHint, style: theme.textTheme.bodySmall),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
