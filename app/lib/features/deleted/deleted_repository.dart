import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';

/// What the server keeps for 30 days and can put back.
enum DeletedKind {
  activity('activities'),
  assignment('assignments'),
  attendance('attendance'),
  schedule('attendance-schedules'),
  folder('folders'),
  announcement('announcements'),
  discussion('discussions'),
  reply('discussions');

  const DeletedKind(this._path);
  final String _path;

  /// The kind of the lists that show it (`aiTargetLabel`, `refreshAfterAiUndo`); a reply is part of its discussion.
  String get target => this == reply ? discussion.name : name;

  /// [parentId] is the topic of a reply.
  String restorePath(String id, [String? parentId]) => this == reply ? '/$_path/$parentId/replies/$id/restore' : '/$_path/$id/restore';
}

/// One row of "Recently deleted" (`GET /courses/{cid}/deleted`).
class DeletedItem {
  const DeletedItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.deletedAt,
    required this.expiresAt,
    this.parentId,
    this.deletedBy,
  });

  static DeletedItem fromJson(Map<String, dynamic> j) => DeletedItem(
    kind: DeletedKind.values.asNameMap()[j['kind']],
    id: j['id'] as String,
    title: j['title'] as String,
    deletedAt: (j['deleted_at'] as num).toInt(),
    expiresAt: (j['expires_at'] as num).toInt(),
    parentId: j['parent_id'] as String?,
    deletedBy: j['deleted_by'] as String?,
  );

  /// Null for a kind a later server added: the row is not shown.
  final DeletedKind? kind;
  final String id;
  final String title;
  final int deletedAt;
  final int expiresAt;
  final String? parentId;
  final String? deletedBy;
}

class DeletedRepository {
  DeletedRepository(this._api);
  final ApiClient _api;

  Future<Page<DeletedItem>> list(String courseId, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/deleted', queryParameters: {'cursor': ?cursor});
    final page = Page.fromJson(res.data!, DeletedItem.fromJson);
    return Page([
      for (final item in page.items)
        if (item.kind != null) item,
    ], page.nextCursor);
  });

  Future<void> restore(DeletedKind kind, String id, {String? parentId}) =>
      apiCall(() => _api.dio.post<void>(kind.restorePath(id, parentId)));
}

/// False where a deletion cannot be taken back (the demo keeps nothing it removed): no "undo" and no list of them.
final restoreOfferedProvider = Provider<bool>((ref) => true);

final deletedRepositoryProvider = Provider((ref) => DeletedRepository(ref.watch(apiClientProvider)));
