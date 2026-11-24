import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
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
    return Scaffold(
      appBar: AppBar(title: Text(id == null ? l10n.annNew : l10n.annEdit)),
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

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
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
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(announcementsRepositoryProvider);
    final a = widget.announcement;
    try {
      if (a == null) {
        await repo.create(widget.courseId, _draft);
      } else {
        await repo.update(a.id, rev: _rev, draft: _draft);
        ref.invalidate(announcementProvider(a.id));
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(a == null ? l10n.annPosted : l10n.annSaved)));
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
    final choice = await showDialog<_ConflictChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.annConflictTitle),
        content: Text(l10n.annConflictMessage),
        actions: [
          TextButton(
            key: const ValueKey('ann-conflict-reload'),
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.reload),
            child: Text(l10n.reload),
          ),
          FilledButton(
            key: const ValueKey('ann-conflict-overwrite'),
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.overwrite),
            child: Text(l10n.annConflictOverwrite),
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
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('ann-title'),
                controller: _title,
                enabled: !_busy,
                maxLength: annTitleMax,
                decoration: InputDecoration(
                  labelText: l10n.annFieldTitle,
                  border: const OutlineInputBorder(),
                  errorText: ErrorCodeMapper.fieldError(l10n, _error, 'title'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('ann-body'),
                controller: _body,
                enabled: !_busy,
                minLines: 4,
                maxLines: 12,
                maxLength: annBodyMax,
                decoration: InputDecoration(
                  labelText: l10n.annFieldBody,
                  border: const OutlineInputBorder(),
                  errorText: ErrorCodeMapper.fieldError(l10n, _error, 'body'),
                ),
              ),
              const Divider(height: 32),
              Row(
                children: [
                  Expanded(child: Text(l10n.annAttachments, style: theme.textTheme.titleMedium)),
                  TextButton.icon(
                    key: const ValueKey('ann-add-attachment'),
                    onPressed: !_busy && _attachmentCount < annMaxAttachments ? _addAttachment : null,
                    icon: const Icon(Icons.attach_file),
                    label: Text(l10n.annAddAttachment),
                  ),
                ],
              ),
              Text(l10n.annAttachmentsHint(annMaxAttachments), style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              for (final f in _kept)
                ListTile(
                  key: ValueKey('ann-kept-${f.fileId}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(f.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
                  title: Text(f.displayName),
                  trailing: IconButton(
                    key: ValueKey('ann-kept-remove-${f.fileId}'),
                    tooltip: l10n.uploadRemove,
                    onPressed: _busy ? null : () => setState(() => _kept.remove(f)),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
              for (final u in _uploads)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: UploadTile(controller: u, onRemove: _busy ? null : () => _removeUpload(u)),
                ),
              const SizedBox(height: 16),
              ErrorBanner(error: _error),
              const SizedBox(height: 16),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  key: const ValueKey('ann-save'),
                  onPressed: enabled ? _save : null,
                  child: Text(widget.announcement == null ? l10n.annPost : l10n.save),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
