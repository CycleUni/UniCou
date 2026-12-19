import '../../core/realtime/live_state.dart' show ContentEvent, ContentFold;
import 'discussion_models.dart';

/// Pure folds of `discussion.changed` / `message.changed` / `message.open` into what a page holds (unit-tested). Each says
/// what to do with the page's data; a page that cannot be told from the event (no content: the server held it back for its
/// size) asks for one read through `fetch`.

/// The topic list: a new topic is offered (`incoming`), not inserted; a changed or deleted one is applied in place; a reply
/// moves the row's count.
ContentFold<DiscussionTopic> foldTopics(List<DiscussionTopic> items, ContentEvent e) {
  if (e.type != 'discussion.changed') return ContentFold(items);
  final at = items.indexWhere((t) => t.id == e.id);
  switch (e.op) {
    case 'topic_create':
      if (at >= 0) return ContentFold(items);
      final item = e.item;
      return item == null ? ContentFold(items, fetchId: e.id) : ContentFold(items, incoming: DiscussionTopic.fromJson(item));
    case 'topic_update':
      if (at < 0) return ContentFold(items);
      final item = e.item;
      if (item == null) return ContentFold(items, fetchId: e.id);
      return ContentFold([...items]..[at] = DiscussionTopic.fromJson(item));
    case 'topic_delete':
      return at < 0 ? ContentFold(items) : ContentFold([...items]..removeAt(at));
    case 'reply_add':
      if (at < 0) return ContentFold(items);
      final n = e.replies?.length ?? 1;
      final last = e.replies?.isNotEmpty ?? false ? DiscussionReply.fromJson(e.replies!.last).createdAt : e.updatedAt;
      return ContentFold([...items]..[at] = items[at].copyWith(replyCount: items[at].replyCount + n, lastReplyAt: last));
    case 'reply_delete':
      if (at < 0) return ContentFold(items);
      final c = items[at].replyCount;
      return ContentFold([...items]..[at] = items[at].copyWith(replyCount: c > 0 ? c - 1 : 0));
  }
  return ContentFold(items);
}

/// The topic page: [topic] folded with an event for it. [hidden] says whether a reply's author must not be shown (the viewer
/// blocked them; the server filters that on a read, so a pushed reply is filtered here), [me] marks the viewer's own.
class TopicFold {
  const TopicFold(this.topic, {this.fetch = false, this.gone = false, this.added = const []});
  final DiscussionTopic topic;

  /// One read of the topic is needed.
  final bool fetch;

  /// The topic was deleted.
  final bool gone;

  /// Replies that were appended (someone else's: the page may announce them).
  final List<DiscussionReply> added;
}

TopicFold foldTopicPage(DiscussionTopic topic, ContentEvent e, {String? me, bool Function(String? authorId)? hidden}) {
  if (e.type != 'discussion.changed' || e.id != topic.id) return TopicFold(topic);
  switch (e.op) {
    case 'topic_delete':
      return TopicFold(topic, gone: true);
    case 'topic_update':
      final item = e.item;
      if (item == null) return TopicFold(topic, fetch: true);
      final next = DiscussionTopic.fromJson(item);
      return TopicFold(next.copyWith(replyCount: topic.replyCount, lastReplyAt: topic.lastReplyAt, replies: topic.replies));
    case 'reply_add':
      final rows = e.replies;
      if (rows == null || rows.isEmpty) return TopicFold(topic, fetch: true);
      final known = {for (final r in topic.replies) r.id};
      final added = <DiscussionReply>[];
      for (final raw in rows) {
        final r = DiscussionReply.fromJson(raw);
        if (known.contains(r.id) || (hidden?.call(r.authorId) ?? false)) continue;
        added.add(r.authorId != null && r.authorId == me ? r.withMine(true) : r);
      }
      if (added.isEmpty) return TopicFold(topic);
      return TopicFold(
        topic.copyWith(
          replyCount: topic.replyCount + added.length,
          lastReplyAt: added.last.createdAt,
          replies: [...topic.replies, ...added],
        ),
        added: [
          for (final r in added)
            if (!r.mine) r,
        ],
      );
    case 'reply_delete':
      final id = e.replyId;
      if (id == null || !topic.replies.any((r) => r.id == id)) return TopicFold(topic);
      return TopicFold(
        topic.copyWith(
          replyCount: topic.replyCount > 0 ? topic.replyCount - 1 : 0,
          replies: [
            for (final r in topic.replies)
              if (r.id != id) r,
          ],
        ),
      );
  }
  return TopicFold(topic);
}

/// A student's thread with the staff. A message pushed to this thread is appended (`mine` is worked out here: the server
/// sends the same message to both sides); `message.open` moves the switch that lets the student write.
class ThreadFold {
  const ThreadFold(this.thread, {this.fetch = false, this.added});
  final MessageThread thread;
  final bool fetch;

  /// The message appended, if it is the other side's.
  final DirectMessage? added;
}

ThreadFold foldThread(MessageThread thread, ContentEvent e, {String? me}) {
  if (e.type == 'message.open') {
    final open = e.open;
    return open == null || open == thread.open
        ? ThreadFold(thread)
        : ThreadFold(MessageThread(open: open, student: thread.student, messages: thread.messages));
  }
  if (e.type != 'message.changed' || e.studentId != thread.student.id || e.op != 'send') return ThreadFold(thread);
  final item = e.item;
  if (item == null) return ThreadFold(thread, fetch: true);
  if (thread.messages.any((m) => m.id == e.id)) return ThreadFold(thread);
  final m = DirectMessage.fromJson(item);
  final senderId = (item['sender'] is Map ? (item['sender'] as Map)['id'] : null) as String?;
  final mine = senderId != null && senderId == me;
  final msg = mine ? m.withMine(true) : m;
  return ThreadFold(
    MessageThread(open: thread.open, student: thread.student, messages: [...thread.messages, msg]),
    added: mine ? null : msg,
  );
}

/// The staff's list of threads: a message moves its thread to the top with the new last line (a thread new to the list needs
/// the student, which only the staff copy of the event has).
class ThreadsFold {
  const ThreadsFold(this.list, {this.fetch = false});
  final ThreadList list;
  final bool fetch;
}

ThreadsFold foldThreads(ThreadList list, ContentEvent e) {
  if (e.type == 'message.open') {
    final open = e.open;
    return open == null || open == list.open ? ThreadsFold(list) : ThreadsFold(ThreadList(open: open, threads: list.threads));
  }
  if (e.type != 'message.changed' || e.op != 'send') return ThreadsFold(list);
  final item = e.item;
  final sid = e.studentId;
  if (item == null || sid == null) return ThreadsFold(list, fetch: true);
  final m = DirectMessage.fromJson(item);
  final at = list.threads.indexWhere((t) => t.student.id == sid);
  final ThreadStudent? student = at >= 0 ? list.threads[at].student : (e.student == null ? null : ThreadStudent.fromJson(e.student!));
  if (student == null) return ThreadsFold(list, fetch: true);
  final prev = at >= 0 ? list.threads[at] : null;
  final next = ThreadSummary(
    student: student,
    lastBody: m.body,
    lastAt: m.createdAt,
    count: (prev?.count ?? 0) + 1,
    awaitingReply: m.fromStudent,
  );
  return ThreadsFold(
    ThreadList(
      open: list.open,
      threads: [
        next,
        for (var i = 0; i < list.threads.length; i++)
          if (i != at) list.threads[i],
      ],
    ),
  );
}
