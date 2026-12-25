import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/new_content_chip.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'announcement_detail.dart';
import 'announcement_live.dart';
import 'announcement_models.dart';
import 'announcements_repository.dart';

/// Course "announcements" tab (T-FBK-01, S-FBK-01): newest first with unread marks, "mark all read";
/// staff post new ones. Wide windows show the selected announcement next to the list; compact ones push
/// `/courses/{cid}/announcements/{nid}`.
class AnnouncementsTab extends ConsumerStatefulWidget {
  const AnnouncementsTab({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AnnouncementsTab> createState() => _AnnouncementsTabState();
}

class _AnnouncementsTabState extends ConsumerState<AnnouncementsTab> {
  late final PagedController<Announcement> _paged = PagedController(_fetch)..loadMore();
  String? _selectedId;
  bool _markingAll = false;
  StreamSubscription<ContentEvent>? _sub;

  /// New announcements pushed while this list is on screen: offered by a chip, put on top when the reader asks.
  final _incoming = <Announcement>[];

  /// A new announcement came without its content: the chip reads the list again.
  bool _stale = false;

  /// The viewer posted one that is not in the list: from here the list is read right after, from another device on the way back.
  bool _missedOwn = false;

  @override
  void initState() {
    super.initState();
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'announcement.changed')
        .cast<ContentEvent>()
        .listen(_onLive);
  }

  void _onLive(ContentEvent e) {
    if (!mounted || (e.courseId.isNotEmpty && e.courseId != widget.courseId)) return;
    final me = ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    final fold = foldAnnouncement(_paged.items, e);
    switch (e.op) {
      case 'update':
        final next = fold.items.where((x) => x.id == e.id).firstOrNull;
        if (next != null && !identical(next, _paged.items.where((x) => x.id == e.id).firstOrNull)) {
          _paged.replaceWhere((x) => x.id == e.id, next);
        }
        if (fold.fetchId != null) spreadFetch(() => _readOne(e.id));
      case 'delete':
        if (_selectedId == e.id) setState(() => _selectedId = null);
        _paged.removeWhere((x) => x.id == e.id);
        _incoming.removeWhere((x) => x.id == e.id);
        setState(() {});
      case 'create':
        // The author's own page already reloads after posting.
        if (e.authorId != null && e.authorId == me) {
          _missedOwn = !_paged.items.any((x) => x.id == e.id);
          return;
        }
        final incoming = fold.incoming;
        if (incoming != null && !_incoming.any((x) => x.id == incoming.id)) {
          setState(() => _incoming.add(incoming));
        } else if (fold.fetchId != null) {
          setState(() => _stale = true);
        }
    }
  }

  Future<void> _readOne(String id) async {
    try {
      final a = await ref.read(announcementsRepositoryProvider).get(id);
      if (mounted) _paged.replaceWhere((x) => x.id == id, a.withRead(_paged.items.where((x) => x.id == id).firstOrNull?.isRead ?? false));
    } on Object {
      // Kept as it was.
    }
  }

  /// The chip: the pushed announcements go on top (or, without their content, the list is read again).
  Future<void> _showIncoming() async {
    final stale = _stale;
    final fresh = [..._incoming];
    setState(() {
      _incoming.clear();
      _stale = false;
    });
    if (stale) return _paged.reload();
    for (final a in fresh) {
      if (!_paged.items.any((x) => x.id == a.id)) _paged.insert(0, a);
    }
  }

  Future<Page<Announcement>> _fetch(String? cursor) async {
    if (cursor == null) _missedOwn = false;
    final p = await ref.read(announcementsRepositoryProvider).list(widget.courseId, cursor: cursor);
    if (mounted) ref.read(announcementUnreadProvider(widget.courseId).notifier).set(p.unreadCount);
    return p.page;
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _paged.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final saved = await context.push<bool>('/courses/${widget.courseId}/announcements/new');
    if (saved == true && mounted) await _paged.reload();
  }

  Future<void> _open(Announcement a) async {
    if (ListDetail.isSideBySide(context)) {
      setState(() => _selectedId = a.id);
      return;
    }
    final away = AwayFromList(ref, widget.courseId);
    await context.push<bool>('/courses/${widget.courseId}/announcements/${a.id}');
    if (!mounted) return;
    // Edits and deletes happened on the detail page.
    if (_missedOwn || away.mayHaveChanged) return _paged.reload();
    _applyRead();
  }

  /// Rows marked read on their own page (the answer may come after the way back: see the listener in build).
  void _applyRead() {
    final read = ref.read(announcementsReadProvider(widget.courseId));
    for (final id in [
      for (final x in _paged.items)
        if (!x.isRead && read.contains(x.id)) x.id,
    ]) {
      _markedRead(id);
    }
  }

  void _markedRead(String id) => _paged.replaceWhere((x) => x.id == id, _paged.items.firstWhere((x) => x.id == id).asRead());

  Future<void> _markAllRead() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final courseId = widget.courseId;
    final toast = UToaster.of(context);
    setState(() => _markingAll = true);
    try {
      await ref.read(announcementsRepositoryProvider).markAllRead(courseId);
      container.read(announcementUnreadProvider(courseId).notifier).set(0);
      if (!mounted) return;
      for (final a in [..._paged.items]) {
        if (!a.isRead) _paged.replaceWhere((x) => x.id == a.id, a.asRead());
      }
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final role = ref.watch(courseProvider(widget.courseId)).value?.role;
    final staff = role?.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final unread = ref.watch(announcementUnreadProvider(widget.courseId)) ?? 0;
    final twoPanes = ListDetail.isSideBySide(context);
    // The socket came back after a gap: nothing was replayed, so read the list once more.
    ref.listen(liveProvider(widget.courseId).select((s) => s.reconnectRevision), (prev, next) {
      if (prev == null || prev == next) return;
      spreadFetch(() {
        if (!mounted) return;
        _incoming.clear();
        _stale = false;
        _paged.reload();
      });
    });
    ref.listen(announcementsReadProvider(widget.courseId), (_, _) => _applyRead());
    listenAiUndone(ref, widget.courseId, const {'announcement'}, _paged.reload);
    final news = _incoming.length + (_stale ? 1 : 0);

    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (staff && !archived)
                UButton(key: const ValueKey('ann-new'), onPressed: _new, icon: AppIcons.plus, label: Text(l10n.annNew)),
              if (unread > 0)
                UButton.quiet(
                  key: const ValueKey('ann-read-all'),
                  onPressed: _markingAll ? null : _markAllRead,
                  icon: AppIcons.checkCheck,
                  label: Text(l10n.annMarkAllRead(unread)),
                ),
            ],
          ),
        ),
        if (news > 0) NewContentChip(label: l10n.liveNewAnnouncements(news), onTap: _showIncoming),
        Expanded(
          child: URefresh(
            onRefresh: _paged.reload,
            child: PagedListView<Announcement>(
              controller: _paged,
              // Object cards: 16 px page margin, 12 px between objects (no ruled lines).
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
              // D22: staff create the first announcement from the empty state; students get the next step.
              empty: EmptyView(
                key: const ValueKey('ann-empty'),
                icon: AppIcons.megaphone,
                message: l10n.annEmpty,
                hint: staff ? null : l10n.emptyStudentAnnHint,
                action: staff && !archived
                    ? UButton(key: const ValueKey('ann-empty-new'), onPressed: _new, icon: AppIcons.plus, label: Text(l10n.annNew))
                    : null,
              ),
              itemBuilder: (context, a) => _AnnouncementTile(
                courseId: widget.courseId,
                announcement: a,
                selected: twoPanes && a.id == _selectedId,
                onTap: () => _open(a),
              ),
            ),
          ),
        ),
      ],
    );

    Widget? detail;
    if (_selectedId != null) {
      final a = _paged.items.where((x) => x.id == _selectedId).firstOrNull;
      if (a != null) {
        detail = SingleChildScrollView(
          child: AnnouncementView(
            courseId: widget.courseId,
            announcement: a,
            onRead: () => _markedRead(a.id),
            onEdited: _paged.reload,
            onDeleted: () {
              setState(() => _selectedId = null);
              _paged.removeWhere((x) => x.id == a.id);
            },
          ),
        );
      }
    }

    // Tab pages sit in the shell's nested navigator: give the rows a paper ground of their own.
    return ColoredBox(
      color: context.appColors.paper,
      child: ListenableBuilder(
        listenable: _paged,
        builder: (context, _) => ListDetail(
          list: list,
          detail: detail,
          onCloseDetail: () => setState(() => _selectedId = null),
          placeholder: EmptyView(icon: AppIcons.megaphone, message: l10n.annPickOne),
        ),
      ),
    );
  }
}

class _AnnouncementTile extends StatelessWidget {
  const _AnnouncementTile({required this.courseId, required this.announcement, required this.selected, required this.onTap});
  final String courseId;
  final Announcement announcement;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final a = announcement;
    final unread = !a.isRead;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UObjectRow(
        key: ValueKey('ann-${a.id}'),
        selected: selected,
        leading: unread
            ? UBadge(key: ValueKey('ann-unread-${a.id}'), dot: true, child: const Icon(AppIcons.megaphone))
            : const Icon(AppIcons.megaphone),
        title: AiMarked(
          courseId: courseId,
          target: 'announcement',
          id: a.id,
          child: Text(
            a.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: unread ? const TextStyle(fontWeight: FontWeight.bold) : null,
          ),
        ),
        subtitle: Text(
          [
            if (a.authorName != null && a.authorName!.isNotEmpty) a.authorName!,
            dateTime(a.publishedAt),
            if (a.attachments.isNotEmpty) l10n.annAttachmentCount(a.attachments.length),
            if (unread) l10n.annUnread,
          ].join(' · '),
          style: unread ? TextStyle(color: c.accent) : null,
        ),
        onTap: onTap,
      ),
    );
  }
}
