import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// The realtime event carrying a [ProjectorCursor] (SDD §22.51.1).
const projectorCursorEvent = 'projector.cursor';

/// What this account's projector shows in one course, shared with this account's phone remote.
class ProjectorCursor {
  const ProjectorCursor({this.activityId, this.item = 0, this.screens = 0});

  factory ProjectorCursor.fromJson(Map<String, dynamic> j) => ProjectorCursor(
    activityId: j['activity_id'] as String?,
    item: (j['item'] as num?)?.toInt() ?? 0,
    screens: (j['screens'] as num?)?.toInt() ?? 0,
  );

  final String? activityId;
  final int item;

  /// Projector pages of this account connected right now.
  final int screens;
}

class ProjectorRepository {
  ProjectorRepository(this._api);
  final ApiClient _api;

  Future<ProjectorCursor> get(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/projector');
    return ProjectorCursor.fromJson(res.data!);
  });

  Future<ProjectorCursor> move(String cid, String activityId, int item) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/projector', data: {'activity_id': activityId, 'item': item});
    return ProjectorCursor.fromJson(res.data!);
  });
}

final projectorRepositoryProvider = Provider<ProjectorRepository>((ref) => ProjectorRepository(ref.watch(apiClientProvider)));
