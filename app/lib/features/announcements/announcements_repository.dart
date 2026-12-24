import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' show idempotentCreateOptions;
import '../../core/network/providers.dart';
import '../courses/course_badges.dart';
import 'announcement_models.dart';

/// Backend limits (SDD §9.2 announcements; `POLICY.ANNOUNCEMENT_*`).
const annTitleMax = 100;
const annBodyMax = 10000;
const annMaxAttachments = 5;

/// Announcement endpoints (T-FBK-01, S-FBK-01).
class AnnouncementsRepository {
  AnnouncementsRepository(this._api);
  final ApiClient _api;

  /// Newest first, with the viewer's unread count.
  Future<AnnouncementPage> list(String cid, {String? cursor, int limit = 20}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/announcements',
      queryParameters: {'limit': limit, 'cursor': ?cursor},
    );
    return AnnouncementPage.fromJson(res.data!);
  });

  Future<Announcement> get(String nid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/announcements/$nid');
    return Announcement.fromJson(res.data!);
  });

  /// [idempotencyKey]: the editor form's key (D30), reused on a manual retry so it cannot post twice.
  Future<Announcement> create(String cid, AnnouncementDraft d, {String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/announcements',
      data: {'title': d.title.trim(), 'body': d.body, 'attachment_ids': d.attachmentIds},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return Announcement.fromJson(res.data!);
  });

  /// Optimistic update on `rev`; a stale one answers 409 `common.errConflict`.
  Future<Announcement> update(String nid, {required int rev, required AnnouncementDraft draft}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/announcements/$nid',
      data: {'rev': rev, 'title': draft.title.trim(), 'body': draft.body, 'attachment_ids': draft.attachmentIds},
    );
    return Announcement.fromJson(res.data!);
  });

  Future<void> delete(String nid) => apiCall(() => _api.dio.delete<void>('/announcements/$nid'));

  Future<void> markRead(String nid) => apiCall(() => _api.dio.put<void>('/announcements/$nid/read'));

  Future<void> markAllRead(String cid) => apiCall(() => _api.dio.put<void>('/courses/$cid/announcements/read'));
}

final announcementsRepositoryProvider = Provider<AnnouncementsRepository>((ref) => AnnouncementsRepository(ref.watch(apiClientProvider)));

/// Unread announcements of a course for the tab badge (S-FBK-01). Taken from the course's tab counts (read as the
/// course opens and again on tab switches) and kept in step by the announcements tab (every list page carries the
/// count; reading lowers it). null = unknown (not loaded yet, or the request failed — no badge then).
final announcementUnreadProvider = NotifierProvider.autoDispose.family<AnnouncementUnread, int?, String>(AnnouncementUnread.new);

class AnnouncementUnread extends Notifier<int?> {
  AnnouncementUnread(this.courseId);
  final String courseId;

  @override
  int? build() {
    ref.listen(courseBadgesProvider(courseId).select((b) => b?.announcements), (_, n) {
      if (n != null) state = n;
    });
    return ref.read(courseBadgesProvider(courseId))?.announcements;
  }

  void set(int n) => state = n < 0 ? 0 : n;

  /// A new announcement by someone else arrived over the socket: no read of the server.
  void increment() => state = (state ?? 0) + 1;

  void decrement() {
    final s = state;
    if (s != null && s > 0) state = s - 1;
  }
}

/// Announcements marked read on their own page by id: the list below it follows without reading again.
final announcementsReadProvider = NotifierProvider.family<AnnouncementsRead, Set<String>, String>(AnnouncementsRead.new);

class AnnouncementsRead extends Notifier<Set<String>> {
  AnnouncementsRead(this.courseId);
  final String courseId;

  @override
  Set<String> build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null)); // another person has read nothing yet
    return const {};
  }

  void add(String id) => state = {...state, id};
}
