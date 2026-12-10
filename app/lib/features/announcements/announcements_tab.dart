import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/list_detail.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'announcement_detail.dart';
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

  Future<Page<Announcement>> _fetch(String? cursor) async {
    final p = await ref.read(announcementsRepositoryProvider).list(widget.courseId, cursor: cursor);
    if (mounted) ref.read(announcementUnreadProvider(widget.courseId).notifier).set(p.unreadCount);
    return p.page;
  }

  @override
  void dispose() {
    _paged.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final saved = await context.push<bool>('/courses/${widget.courseId}/announcements/new');
    if (saved == true && mounted) await _paged.reload();
  }

  Future<void> _open(Announcement a) async {
    if (WindowSize.of(context).showsTwoPanes) {
      setState(() => _selectedId = a.id);
      return;
    }
    await context.push<bool>('/courses/${widget.courseId}/announcements/${a.id}');
    // Read marks, edits and deletes happened on the detail page.
    if (mounted) await _paged.reload();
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
    final twoPanes = WindowSize.of(context).showsTwoPanes;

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
        Expanded(
          child: URefresh(
            onRefresh: _paged.reload,
            child: PagedListView<Announcement>(
              controller: _paged,
              empty: EmptyView(key: const ValueKey('ann-empty'), icon: AppIcons.megaphone, message: l10n.annEmpty),
              itemBuilder: (context, a) =>
                  _AnnouncementTile(announcement: a, selected: twoPanes && a.id == _selectedId, onTap: () => _open(a)),
            ),
          ),
        ),
      ],
    );

    Widget? detail;
    if (twoPanes && _selectedId != null) {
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
          placeholder: EmptyView(icon: AppIcons.megaphone, message: l10n.annPickOne),
        ),
      ),
    );
  }
}

class _AnnouncementTile extends StatelessWidget {
  const _AnnouncementTile({required this.announcement, required this.selected, required this.onTap});
  final Announcement announcement;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final a = announcement;
    final unread = !a.isRead;
    return URow(
      key: ValueKey('ann-${a.id}'),
      selected: selected,
      leading: unread
          ? UBadge(key: ValueKey('ann-unread-${a.id}'), dot: true, child: const Icon(AppIcons.megaphone))
          : const Icon(AppIcons.megaphone),
      title: Text(
        a.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: unread ? const TextStyle(fontWeight: FontWeight.bold) : null,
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
    );
  }
}
