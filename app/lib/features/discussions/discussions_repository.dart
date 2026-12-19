import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' show idempotentCreateOptions;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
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

  Future<DiscussionTopic> create(String cid, {required String title, required String body}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/discussions', data: {'title': title.trim(), 'body': body}, options: idempotentCreateOptions());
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

  Future<DiscussionReply> reply(String did, String body) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/discussions/$did/replies', data: {'body': body}, options: idempotentCreateOptions());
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

  Future<DirectMessage> send(String cid, String studentId, String body) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/messages/$studentId', data: {'body': body}, options: idempotentCreateOptions());
    return DirectMessage.fromJson(res.data!);
  });

  Future<bool> setMessagesOpen(String cid, {required bool open}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/messages/open', data: {'open': open});
    return res.data!['open'] == true;
  });
}

final discussionsRepositoryProvider = Provider<DiscussionsRepository>((ref) => DiscussionsRepository(ref.watch(apiClientProvider)));

/// One topic with its replies.
final discussionTopicProvider = FutureProvider.autoDispose.family<DiscussionTopic, String>(
  (ref, did) => ref.watch(discussionsRepositoryProvider).get(did),
  retry: noRetry,
);

/// The staff's thread list of a course.
final messageThreadsProvider = FutureProvider.autoDispose.family<ThreadList, String>(
  (ref, cid) => ref.watch(discussionsRepositoryProvider).threads(cid),
  retry: noRetry,
);

/// One student's thread: (course id, student id).
final messageThreadProvider = FutureProvider.autoDispose.family<MessageThread, (String, String)>(
  (ref, key) => ref.watch(discussionsRepositoryProvider).thread(key.$1, key.$2),
  retry: noRetry,
);
