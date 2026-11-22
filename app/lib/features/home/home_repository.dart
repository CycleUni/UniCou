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
final homeProvider = FutureProvider<HomeSummary>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(homeRepositoryProvider).get();
}, retry: noRetry);
