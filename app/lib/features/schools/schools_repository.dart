import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// Schools users can pick from (`GET /schools`, public; docs/04-admin.md §4.3).
class SchoolsRepository {
  SchoolsRepository(this._api);
  final ApiClient _api;

  Future<List<SchoolRef>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/schools');
    return [for (final s in (res.data!['results'] as List).whereType<Map<String, dynamic>>()) SchoolRef.fromJson(s)];
  });
}

final schoolsRepositoryProvider = Provider<SchoolsRepository>((ref) => SchoolsRepository(ref.watch(apiClientProvider)));

/// Loaded when the picker opens; the list is short-lived server side (`max-age=60`).
final schoolsProvider = FutureProvider.autoDispose<List<SchoolRef>>((ref) => ref.watch(schoolsRepositoryProvider).list(), retry: noRetry);
