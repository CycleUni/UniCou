import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_download.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../ai_changes/ai_mark.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../deleted/deleted_repository.dart' show DeletedKind;
import '../deleted/deleted_undo.dart';
import 'announcement_live.dart';
import 'announcement_models.dart';
import 'announcements_repository.dart';

/// One announcement by id (detail route, editor), kept current by the course socket: an edit by someone else is applied in place
/// (the viewer's read mark stays), a delete reads again and shows "not found", a reconnect reads once more (nothing is replayed).
final announcementProvider = AsyncNotifierProvider.autoDispose.family<AnnouncementNotifier, Announcement, String>(
  AnnouncementNotifier.new,
  retry: noRetry,
);

class AnnouncementNotifier extends AsyncNotifier<Announcement> {
  AnnouncementNotifier(this.id);
  final String id;

  @override
  Future<Announcement> build() async {
    final a = await ref.watch(announcementsRepositoryProvider).get(id);
    if (!ref.mounted) return a;
    final live = liveProvider(a.courseId);
    final sub = ref
        .read(live.notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'announcement.changed' && e.id == id)
        .cast<ContentEvent>()
        .listen(_onEvent);
    ref.onDispose(sub.cancel);
    ref.listen(live.select((s) => s.reconnectRevision), (prev, next) {
      if (prev != null && next != prev) spreadFetch(_read);
    });
    return a;
  }

  void _onEvent(ContentEvent e) {
    final cur = state.value;
    if (cur == null) return;
    if (e.op == 'delete') return ref.invalidateSelf(); // the read answers "not found"
    final fold = foldAnnouncement([cur], e);
    if (fold.fetchId != null) return spreadFetch(_read);
    if (!identical(fold.items.first, cur)) state = AsyncData(fold.items.first);
  }

  Future<void> _read() async {
    try {
      final a = await ref.read(announcementsRepositoryProvider).get(id);
      if (ref.mounted) state = AsyncData(a.withRead(state.value?.isRead ?? a.isRead));
    } on Object {
      // Kept as it was.
    }
  }
}

/// `/courses/{cid}/announcements/{nid}` (compact screens, push deep links to one announcement).
class AnnouncementRoutePage extends ConsumerWidget {
  const AnnouncementRoutePage({super.key, required this.courseId, required this.announcementId});
  final String courseId;
  final String announcementId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(announcementProvider(announcementId));
    return UPage(
      title: Text(l10n.annTitle),
      showTitle: false,
      onRefresh: () => ref.refresh(announcementProvider(announcementId).future),
      body: AsyncView<Announcement>(
        value: value,
        onRetry: () => ref.invalidate(announcementProvider(announcementId)),
        describeError: ErrorCodeMapper.describe,
        errorSubject: l10n.annTitle,
        data: (a) => SingleChildScrollView(
          padding: EdgeInsets.zero.clearOfBottom(context),
          child: AnnouncementView(
            courseId: courseId,
            announcement: a,
            onEdited: () => ref.invalidate(announcementProvider(announcementId)),
            onDeleted: () {
              if (context.mounted) context.pop(true);
            },
          ),
        ),
      ),
    );
  }
}

/// Title, author, times, body and attachments. Marks the announcement read when shown (S-FBK-01); staff
/// get edit and delete.
class AnnouncementView extends ConsumerStatefulWidget {
  const AnnouncementView({super.key, required this.courseId, required this.announcement, this.onRead, this.onEdited, this.onDeleted});

  final String courseId;
  final Announcement announcement;
  final VoidCallback? onRead;
  final VoidCallback? onEdited;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<AnnouncementView> createState() => _AnnouncementViewState();
}

class _AnnouncementViewState extends ConsumerState<AnnouncementView> {
  bool _busy = false;
  Object? _error;
  final Set<String> _marked = {};

  @override
  void initState() {
    super.initState();
    _markRead();
  }

  @override
  void didUpdateWidget(AnnouncementView old) {
    super.didUpdateWidget(old);
    if (old.announcement.id != widget.announcement.id) {
      _error = null;
      _markRead();
    }
  }

  Future<void> _markRead() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final courseId = widget.courseId;
    final onRead = widget.onRead;
    final a = widget.announcement;
    if (a.isRead || !_marked.add(a.id)) return;
    try {
      await ref.read(announcementsRepositoryProvider).markRead(a.id);
      container.read(announcementUnreadProvider(courseId).notifier).decrement();
      container.read(announcementsReadProvider(courseId).notifier).add(a.id);
      onRead?.call();
    } on Object {
      // Stays unread; the next visit tries again.
      _marked.remove(a.id);
    }
  }

  Future<void> _edit() async {
    final saved = await context.push<bool>('/courses/${widget.courseId}/announcements/${widget.announcement.id}/edit');
    if (saved == true) widget.onEdited?.call();
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.annDelete, message: l10n.annDeleteConfirm, confirmLabel: l10n.delete, destructive: true)) {
      return;
    }
    if (!mounted) return;
    final notice = DeletedNotice.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(announcementsRepositoryProvider).delete(widget.announcement.id);
      notice.show(widget.courseId, DeletedKind.announcement, widget.announcement.id, message: l10n.annDeleted);
      if (!mounted) return;
      widget.onDeleted?.call();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final a = widget.announcement;
    final staff = ref.watch(courseProvider(widget.courseId)).value?.role.isStaff ?? false;
    final meta = [
      if (a.authorName != null && a.authorName!.isNotEmpty) a.authorName!,
      dateTime(a.publishedAt),
      if (a.edited) l10n.annEditedAt(dateTime(a.updatedAt)),
    ].join(' · ');
    return PageColumn(
      width: PageWidth.form,
      child: Padding(
        key: ValueKey('ann-view-${a.id}'),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AiMarked(
              courseId: widget.courseId,
              target: 'announcement',
              id: a.id,
              child: Text(a.title, key: const ValueKey('ann-view-title'), style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: 4),
            Text(meta, key: const ValueKey('ann-view-meta'), style: theme.textTheme.bodySmall),
            if (staff) ...[
              const SizedBox(height: 8),
              ActionBar.of(
                padding: EdgeInsets.zero,
                moreKey: const ValueKey('ann-more'),
                actions: [
                  PageAction(key: const ValueKey('ann-edit'), onPressed: _busy ? null : _edit, icon: AppIcons.pencil, label: l10n.annEdit),
                  PageAction(
                    key: const ValueKey('ann-delete'),
                    destructive: true,
                    onPressed: _busy ? null : _delete,
                    icon: AppIcons.trash2,
                    label: l10n.delete,
                  ),
                ],
              ),
            ],
            ErrorBanner(error: _error),
            if (a.body.isNotEmpty) ...[const SizedBox(height: 16), USelectableText(a.body, key: const ValueKey('ann-view-body'))],
            if (a.attachments.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(l10n.annAttachments, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              for (final f in a.attachments)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: UObjectRow(
                    key: ValueKey('ann-attachment-${f.fileId}'),
                    dense: true,
                    leading: Icon(f.isImage ? AppIcons.image : AppIcons.fileText),
                    title: Text(f.displayName),
                    subtitle: f.sizeBytes == null ? null : Text(formatBytes(f.sizeBytes!)),
                    trailing: UIconButton(
                      key: ValueKey('ann-download-${f.fileId}'),
                      tooltip: l10n.uploadDownload,
                      onPressed: () => downloadFile(context, ref, fileId: f.fileId, name: f.displayName),
                      icon: AppIcons.download,
                    ),
                    onTap: () => downloadFile(context, ref, fileId: f.fileId, name: f.displayName),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
