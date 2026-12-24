import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' show idempotentCreateOptions;
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import '../../core/realtime/live_state.dart' show ContentEvent;
import '../../shared/paging/paged.dart';
import '../safety/safety_repository.dart' show blockedUsersProvider;
import 'discussion_live.dart';
import 'discussion_models.dart';

/// Backend limits (`POLICY.DISCUSSION_*`, SDD §22.24).
const discTitleMax = 100;
const discBodyMax = 5000;
const discReplyMax = 2000;

/// Discussion board and messages to the teacher (T-FBK-04, S-FBK-03; SDD §22.24).
class DiscussionsRepository {
  DiscussionsRepository(this._api);
  final ApiClient _api;

  /// Newest first.
  Future<Page<DiscussionTopic>> list(String cid, {String? cursor, int limit = 20}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/discussions', queryParameters: {'limit': limit, 'cursor': ?cursor});
    return DiscussionTopic.page(res.data!);
  });

  /// The topic with every reply.
  Future<DiscussionTopic> get(String did) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/discussions/$did');
    return DiscussionTopic.fromJson(res.data!);
  });

  /// [idempotencyKey]: the form's key (D30), reused on a manual retry so it cannot create twice.
  Future<DiscussionTopic> create(String cid, {required String title, required String body, String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/discussions',
      data: {'title': title.trim(), 'body': body},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return DiscussionTopic.fromJson(res.data!);
  });

  /// Any of the fields; `repliesOpen` alone does not mark the topic edited.
  Future<DiscussionTopic> update(String did, {String? title, String? body, bool? repliesOpen}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/discussions/$did',
      data: {'title': ?title?.trim(), 'body': ?body, 'replies_open': ?repliesOpen},
    );
    return DiscussionTopic.fromJson(res.data!);
  });

  Future<void> delete(String did) => apiCall(() => _api.dio.delete<void>('/discussions/$did'));

  /// [idempotencyKey]: the composer's key (D30), reused on a manual retry so it cannot post twice.
  Future<DiscussionReply> reply(String did, String body, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/discussions/$did/replies',
      data: {'body': body},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return DiscussionReply.fromJson(res.data!);
  });

  Future<void> deleteReply(String did, String replyId) => apiCall(() => _api.dio.delete<void>('/discussions/$did/replies/$replyId'));

  /// Staff: every student's thread, latest first.
  Future<ThreadList> threads(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/messages');
    return ThreadList.fromJson(res.data!);
  });

  /// One student's thread (a student passes their own id).
  Future<MessageThread> thread(String cid, String studentId) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/messages/$studentId');
    return MessageThread.fromJson(res.data!);
  });

  /// [idempotencyKey]: the composer's key (D30), reused on a manual retry so it cannot send twice.
  Future<DirectMessage> send(String cid, String studentId, String body, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/messages/$studentId',
      data: {'body': body},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return DirectMessage.fromJson(res.data!);
  });

  Future<bool> setMessagesOpen(String cid, {required bool open}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/messages/open', data: {'open': open});
    return res.data!['open'] == true;
  });
}

final discussionsRepositoryProvider = Provider<DiscussionsRepository>((ref) => DiscussionsRepository(ref.watch(apiClientProvider)));

/// Wires a page's data to the course socket for as long as it is watched: [apply] folds each content event (return true
/// when it changed the data), and a reconnect reads once more (events are not replayed), spread over a few seconds.
StreamSubscription<ContentEvent> _follow(Ref ref, String courseId, Future<void> Function(ContentEvent) apply, void Function() refetch) {
  ref.listen(liveProvider(courseId).select((s) => s.reconnectRevision), (prev, next) {
    if (prev != null && next != prev) spreadFetch(() => ref.mounted ? refetch() : null);
  });
  return ref
      .read(liveProvider(courseId).notifier)
      .events
      .map(ContentEvent.parse)
      .where((e) => e != null)
      .cast<ContentEvent>()
      .listen(apply);
}

/// One topic with its replies, kept current by the socket (a reply is appended, never re-read).
final discussionTopicProvider = AsyncNotifierProvider.autoDispose.family<DiscussionTopicNotifier, DiscussionTopic, String>(
  DiscussionTopicNotifier.new,
  retry: noRetry,
);

class DiscussionTopicNotifier extends AsyncNotifier<DiscussionTopic> {
  DiscussionTopicNotifier(this.topicId);
  final String topicId;
  Set<String>? _blocked;

  @override
  Future<DiscussionTopic> build() async {
    final topic = await ref.watch(discussionsRepositoryProvider).get(topicId);
    if (!ref.mounted) return topic;
    final sub = _follow(ref, topic.courseId, _onEvent, _read);
    ref.onDispose(sub.cancel);
    return topic;
  }

  /// A reply by someone this viewer blocked is not shown (the server leaves it out of a read; a pushed one is filtered here).
  Future<bool> _isBlocked(String? authorId) async {
    if (authorId == null) return false;
    try {
      _blocked ??= {for (final b in await ref.read(blockedUsersProvider.future)) b.userId};
    } on Object {
      return false;
    }
    return _blocked!.contains(authorId);
  }

  Future<void> _onEvent(ContentEvent e) async {
    final cur = state.value;
    if (cur == null || e.id != topicId) return;
    final me = ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    var blocked = const <String>{};
    if (e.op == 'reply_add') {
      final authors = {for (final r in e.replies ?? const <Map<String, dynamic>>[]) (r['author'] as Map?)?['id'] as String?};
      final hidden = <String>{};
      for (final a in authors) {
        if (a != null && a != me && await _isBlocked(a)) hidden.add(a);
      }
      blocked = hidden;
    }
    if (!ref.mounted) return;
    final fold = foldTopicPage(state.value ?? cur, e, me: me, hidden: (id) => id != null && blocked.contains(id));
    if (fold.gone) return ref.invalidateSelf();
    if (fold.fetch) return spreadFetch(_read);
    state = AsyncData(fold.topic);
  }

  Future<void> _read() async {
    try {
      final t = await ref.read(discussionsRepositoryProvider).get(topicId);
      if (ref.mounted) state = AsyncData(t);
    } on Object {
      // Kept as it was; a pull to refresh reads again.
    }
  }
}

/// The staff's thread list of a course, kept current by the socket.
final messageThreadsProvider = AsyncNotifierProvider.autoDispose.family<MessageThreadsNotifier, ThreadList, String>(
  MessageThreadsNotifier.new,
  retry: noRetry,
);

class MessageThreadsNotifier extends AsyncNotifier<ThreadList> {
  MessageThreadsNotifier(this.courseId);
  final String courseId;

  @override
  Future<ThreadList> build() async {
    final sub = _follow(ref, courseId, _onEvent, _read);
    ref.onDispose(sub.cancel);
    return ref.watch(discussionsRepositoryProvider).threads(courseId);
  }

  Future<void> _onEvent(ContentEvent e) async {
    final cur = state.value;
    if (cur == null || (e.type != 'message.changed' && e.type != 'message.open')) return;
    final fold = foldThreads(cur, e);
    if (fold.fetch) return spreadFetch(_read);
    state = AsyncData(fold.list);
  }

  Future<void> _read() async {
    try {
      final l = await ref.read(discussionsRepositoryProvider).threads(courseId);
      if (ref.mounted) state = AsyncData(l);
    } on Object {
      // Kept as it was.
    }
  }
}

/// One student's thread: (course id, student id), kept current by the socket (a message is appended, never re-read).
final messageThreadProvider = AsyncNotifierProvider.autoDispose.family<MessageThreadNotifier, MessageThread, (String, String)>(
  MessageThreadNotifier.new,
  retry: noRetry,
);

class MessageThreadNotifier extends AsyncNotifier<MessageThread> {
  MessageThreadNotifier(this.key);
  final (String, String) key;

  @override
  Future<MessageThread> build() async {
    final sub = _follow(ref, key.$1, _onEvent, _read);
    ref.onDispose(sub.cancel);
    return ref.watch(discussionsRepositoryProvider).thread(key.$1, key.$2);
  }

  Future<void> _onEvent(ContentEvent e) async {
    final cur = state.value;
    if (cur == null) return;
    final fold = foldThread(cur, e, me: ref.read(authStateProvider.select((a) => a is SignedIn ? a.userId : null)));
    if (fold.fetch) return spreadFetch(_read);
    if (!identical(fold.thread, cur)) state = AsyncData(fold.thread);
  }

  /// The viewer's own message, from the answer to sending it (the socket's copy of it is then known already). Without an open
  /// channel the other side's messages may be missing too: read them.
  void sent(DirectMessage m) {
    final cur = state.value;
    if (cur == null || ref.read(liveProvider(key.$1)).status != LiveStatus.open) return ref.invalidateSelf();
    if (cur.messages.any((x) => x.id == m.id)) return;
    state = AsyncData(MessageThread(open: cur.open, student: cur.student, messages: [...cur.messages, m.withMine(true)]));
  }

  Future<void> _read() async {
    try {
      final t = await ref.read(discussionsRepositoryProvider).thread(key.$1, key.$2);
      if (ref.mounted) state = AsyncData(t);
    } on Object {
      // Kept as it was.
    }
  }
}
