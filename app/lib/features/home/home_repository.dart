import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/time/clock.dart';
import 'home_models.dart';

class HomeRepository {
  HomeRepository(this._api, this._clock);
  final ApiClient _api;
  final DateTime Function() _clock;

  Future<HomeSummary> get() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/home');
    return HomeSummary.fromJson(res.data ?? const {}, receivedAt: _clock().millisecondsSinceEpoch);
  });
}

final homeRepositoryProvider = Provider<HomeRepository>((ref) => HomeRepository(ref.watch(apiClientProvider), ref.watch(clockProvider)));

/// Home summary of the signed-in user; a different user (sign-out, sign-in) starts from scratch.
final homeProvider = AsyncNotifierProvider<HomeController, HomeSummary>(HomeController.new, retry: noRetry);

class HomeController extends AsyncNotifier<HomeSummary> {
  @override
  Future<HomeSummary> build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return ref.watch(homeRepositoryProvider).get();
  }

  /// A `home.changed` nudge that carries its row (`op: upsert` / `remove`, SDD §22.10): applied in place, no request.
  /// False when it cannot be (a bare nudge, nothing loaded yet, a row that does not parse): the caller re-reads.
  bool apply(Map<String, dynamic> nudge) {
    final current = state.value;
    if (current == null || state.isLoading) return false;
    switch (nudge['op']) {
      case 'upsert':
        final item = nudge['item'];
        if (item is! Map) return false;
        try {
          state = AsyncData(current.withLive(upsert: HomeLive.fromJson(Map<String, dynamic>.from(item))));
        } on Object {
          return false;
        }
        return true;
      case 'remove':
        final id = nudge['id'];
        if (id is! String) return false;
        state = AsyncData(current.withLive(removeId: id));
        return true;
      default:
        return false;
    }
  }
}
