import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/new_content_chip.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_badges.dart';
import '../courses/course_models.dart';
import '../courses/course_role_gate.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseProvider;
import '../courses/shown_course.dart';
import '../safety/safety_widgets.dart';
import 'discussion_live.dart';
import 'discussion_models.dart';
import 'discussions_repository.dart';
import 'message_thread.dart';
import 'topic_form_dialog.dart';

enum _Section { topics, messages }

/// Course "discussion" tab (T-FBK-04, S-FBK-03; SDD §22.24): public discussion (topics staff open, the class replies) and
/// message-the-teacher (a student's own thread with the teacher) — for staff student messages, every student's thread and the switch
/// that lets students write.
class DiscussionsTab extends ConsumerStatefulWidget {
  const DiscussionsTab({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<DiscussionsTab> createState() => _DiscussionsTabState();
}

class _DiscussionsTabState extends ConsumerState<DiscussionsTab> {
  var _section = _Section.topics;

  @override
  void initState() {
    super.initState();
    // Opening Discussions clears its count.
    Future.microtask(() {
      if (mounted) ref.read(courseBadgesProvider(widget.courseId).notifier).discussionsSeen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // For the name alone; the page behind it waits for the server's.
    final staff = ref.watch(shownCourseProvider(widget.courseId)).value.value?.role.isStaff ?? false;
    final me = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return ColoredBox(
      color: context.appColors.paper,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: USegmented<_Section>(
              key: const ValueKey('disc-sections'),
              expand: true,
              segments: [
                USegment(
                  value: _Section.topics,
                  label: l10n.discTopics,
                  icon: AppIcons.messageSquareText,
                  key: const ValueKey('disc-tab-topics'),
                ),
                USegment(
                  value: _Section.messages,
                  label: staff ? l10n.discMessagesStaff : l10n.discMessagesStudent,
                  icon: AppIcons.messageCircle,
                  key: const ValueKey('disc-tab-messages'),
                ),
              ],
              selected: _section,
              onChanged: (s) => setState(() => _section = s),
            ),
          ),
          Expanded(
            child: switch (_section) {
              _Section.topics => _TopicList(courseId: widget.courseId),
              // Never a guess: a teacher is not given a student's page to write on.
              _Section.messages => CourseRoleGate(
                courseId: widget.courseId,
                builder: (role) => role.isStaff
                    ? _ThreadList(courseId: widget.courseId)
                    : me == null
                    ? const ULoading()
                    : MessageThreadView(courseId: widget.courseId, studentId: me),
              ),
            },
          ),
        ],
      ),
    );
  }
}

class _TopicList extends ConsumerStatefulWidget {
  const _TopicList({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_TopicList> createState() => _TopicListState();
}

class _TopicListState extends ConsumerState<_TopicList> {
  late final PagedController<DiscussionTopic> _paged = PagedController((cursor) {
    if (cursor == null) _missedOwn = false;
    return ref.read(discussionsRepositoryProvider).list(widget.courseId, cursor: cursor);
  })..loadMore();
  StreamSubscription<ContentEvent>? _sub;

  /// Topics pushed while the list is on screen: offered by a chip, put on top when the reader asks.
  final _incoming = <DiscussionTopic>[];
  bool _stale = false;

  /// The viewer's own new topic that is not in the list: from here it is put in from its answer, from another device it is read on
  /// the way back.
  bool _missedOwn = false;

  @override
  void initState() {
    super.initState();
    _sub = ref
        .read(liveProvider(widget.courseId).notifier)
        .events
        .map(ContentEvent.parse)
        .where((e) => e != null && e.type == 'discussion.changed')
        .cast<ContentEvent>()
        .listen(_onLive);
  }

  void _onLive(ContentEvent e) {
    if (!mounted || (e.courseId.isNotEmpty && e.courseId != widget.courseId)) return;
    final fold = foldTopics(_paged.items, e);
    switch (e.op) {
      case 'topic_create':
        final incoming = fold.incoming;
        // The author's own page already reloads after posting.
        if (e.authorId != null && e.authorId == ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null))) {
          _missedOwn = !_paged.items.any((x) => x.id == e.id);
          return;
        }
        if (incoming != null && !_incoming.any((x) => x.id == incoming.id)) {
          setState(() => _incoming.add(incoming));
        } else if (fold.fetchId != null) {
          setState(() => _stale = true);
        }
      case 'topic_delete':
        _paged.removeWhere((x) => x.id == e.id);
        _incoming.removeWhere((x) => x.id == e.id);
        setState(() {});
      default:
        final next = fold.items.where((x) => x.id == e.id).firstOrNull;
        if (next != null && !identical(next, _paged.items.where((x) => x.id == e.id).firstOrNull)) {
          _paged.replaceWhere((x) => x.id == e.id, next);
        }
        if (fold.fetchId != null) spreadFetch(_reloadIfShown);
    }
  }

  void _reloadIfShown() {
    if (mounted) _paged.reload();
  }

  Future<void> _showIncoming() async {
    final stale = _stale;
    final fresh = [..._incoming];
    setState(() {
      _incoming.clear();
      _stale = false;
    });
    if (stale) return _paged.reload();
    for (final t in fresh) {
      if (!_paged.items.any((x) => x.id == t.id)) _paged.insert(0, t);
    }
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _paged.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final topic = await showTopicForm(context, courseId: widget.courseId);
    if (topic == null || !mounted) return;
    // The answer is the row, and the list is newest first; without an open channel others' topics may be missing too.
    if (_paged.items.isEmpty || ref.read(liveProvider(widget.courseId)).status != LiveStatus.open) return _paged.reload();
    _missedOwn = false;
    _paged.insertOrReplace((x) => x.id == topic.id, topic);
  }

  Future<void> _open(DiscussionTopic t) async {
    final away = AwayFromList(ref, widget.courseId);
    await context.push<void>('/courses/${widget.courseId}/discussions/${t.id}');
    // Replies, edits and deletes happened on the topic page (those of others reach this list by themselves).
    if (mounted && (_missedOwn || away.mayHaveChanged)) await _paged.reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final staff = ref.watch(courseProvider(widget.courseId)).value?.role.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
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
    listenAiUndone(ref, widget.courseId, const {'discussion'}, _paged.reload);
    final news = _incoming.length + (_stale ? 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (news > 0) NewContentChip(label: l10n.liveNewTopics(news), onTap: _showIncoming),
        Expanded(
          child: URefresh(
            onRefresh: _paged.reload,
            child: PagedListView<DiscussionTopic>(
              controller: _paged,
              head: staff && !archived
                  ? ActionBar(
                      primary: UButton(key: const ValueKey('disc-new'), onPressed: _new, icon: AppIcons.plus, label: Text(l10n.discNew)),
                      secondary: [CourseReportsButton(courseId: widget.courseId)],
                    )
                  : null,
              emptyHead: staff && !archived ? ActionBar(secondary: [CourseReportsButton(courseId: widget.courseId)]) : null,
              ruled: true,
              // Ruled rows inside the 16 px page margin.
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
              // D22: staff open the first topic from the empty state; students get the next step.
              empty: EmptyView(
                key: const ValueKey('disc-empty'),
                icon: AppIcons.messageSquareText,
                message: l10n.discEmpty,
                action: staff && !archived
                    ? UButton(key: const ValueKey('disc-empty-new'), onPressed: _new, icon: AppIcons.plus, label: Text(l10n.discNew))
                    : null,
              ),
              itemBuilder: (context, t) => UListRow(
                key: ValueKey('disc-${t.id}'),
                leading: const Icon(AppIcons.messageSquareText),
                title: AiMarked(
                  courseId: widget.courseId,
                  target: 'discussion',
                  id: t.id,
                  child: Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                subtitle: Text(
                  [
                    if (t.authorName != null && t.authorName!.isNotEmpty) t.authorName!,
                    dateTime(t.createdAt),
                    l10n.discReplyCount(t.replyCount),
                    if (!t.repliesOpen) l10n.discClosed,
                  ].join(' · '),
                ),
                trailing: const Icon(AppIcons.chevronRight),
                onTap: () => _open(t),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Staff: the switch that lets students write, then every student's thread (awaiting a reply marked).
class _ThreadList extends ConsumerWidget {
  const _ThreadList({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final archived = ref.watch(courseArchivedProvider(courseId));

    Future<void> setOpen(bool open) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final toast = UToaster.of(context);
      try {
        await ref.read(discussionsRepositoryProvider).setMessagesOpen(courseId, open: open);
        container.invalidate(messageThreadsProvider(courseId));
      } on Object catch (e) {
        if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
      }
    }

    Future<void> open(ThreadSummary t) async {
      final away = AwayFromList(ref, courseId);
      await context.push<void>('/courses/$courseId/discussions/messages/${t.student.id}');
      if (context.mounted && away.mayHaveChanged) ref.invalidate(messageThreadsProvider(courseId));
    }

    return AsyncView<ThreadList>(
      value: ref.watch(messageThreadsProvider(courseId)),
      onRetry: () => ref.invalidate(messageThreadsProvider(courseId)),
      describeError: ErrorCodeMapper.describe,
      data: (list) => URefresh(
        onRefresh: () => ref.refresh(messageThreadsProvider(courseId).future),
        child: ListView(
          key: const ValueKey('msg-threads'),
          padding: const EdgeInsets.only(bottom: 24).clearOfBottom(context),
          children: [
            USwitchRow(
              key: const ValueKey('msg-open'),
              title: Text(l10n.msgOpenSwitch),
              subtitle: Text(l10n.msgOpenHint),
              value: list.open,
              onChanged: archived ? null : setOpen,
            ),
            const SizedBox(height: 12),
            if (list.threads.isEmpty) EmptyView(icon: AppIcons.messageCircle, message: l10n.msgEmptyStaff),
            for (final (i, t) in list.threads.indexed)
              Padding(
                // Ruled rows: 16 px page margin (the switch above stays a settings row).
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: UListRow(
                  key: ValueKey('msg-thread-${t.student.id}'),
                  first: i == 0,
                  leading: t.awaitingReply
                      ? UBadge(dot: true, child: const Icon(AppIcons.messageCircle))
                      : const Icon(AppIcons.messageCircle),
                  title: Text(
                    [t.student.displayName ?? '', t.student.studentNo ?? ''].where((s) => s.isNotEmpty).join(' · '),
                    style: t.awaitingReply ? const TextStyle(fontWeight: FontWeight.bold) : null,
                  ),
                  subtitle: Text(
                    [if (t.awaitingReply) l10n.msgAwaiting, t.lastBody].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.awaitingReply ? TextStyle(color: context.appColors.accent) : null,
                  ),
                  trailing: Text(dateTime(t.lastAt), style: Theme.of(context).textTheme.bodySmall),
                  onTap: () => open(t),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
