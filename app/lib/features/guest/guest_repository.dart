import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../activities/activity_models.dart';

/// What `GET /public/activities/{aid}` shows a guest.
class GuestView {
  const GuestView({required this.activity, required this.mine, this.stats});

  final Activity activity;
  final MyResponse mine;

  /// Only once the teacher revealed.
  final ActivityStats? stats;
}

/// The public routes (no account): a guest is known by the token [join] gave this device.
class GuestRepository {
  const GuestRepository(this._api);

  final ApiClient _api;

  Options _as(String token, {String? key}) => Options(headers: {'X-Guest-Token': token}, extra: {idem.idempotencyKey: ?key});

  Future<({String activityId, String token})> join(String code, {String? nickname, String? token}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/public/join',
      data: {'code': code, if (nickname != null && nickname.isNotEmpty) 'nickname': nickname, 'guest_token': ?token},
    );
    return (activityId: res.data!['activity_id'] as String, token: res.data!['guest_token'] as String);
  });

  Future<GuestView> view(String aid, String token) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/public/activities/$aid', options: _as(token));
    final d = res.data!;
    final stats = d['stats'] is Map ? (d['stats'] as Map)['stats'] : null;
    return GuestView(
      activity: Activity.fromJson(Map<String, dynamic>.from(d['activity'] as Map)),
      mine: MyResponse.fromJson(Map<String, dynamic>.from(d['mine'] as Map)),
      stats: stats is Map ? ActivityStats.fromJson(Map<String, dynamic>.from(stats)) : null,
    );
  });

  /// The next open guest question of the same class, or null.
  Future<({String activityId, String code})?> next(String token) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/public/next', options: _as(token));
    final n = res.data!['next'];
    return n is Map ? (activityId: n['activity_id'] as String, code: n['code'] as String) : null;
  });

  Future<List<String>> ticket(String aid, String token) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/public/activities/$aid/ticket', options: _as(token));
    return (res.data!['protocols'] as List<dynamic>).cast<String>();
  });

  /// [key] is kept for every retry of the same answer.
  Future<void> answer(String aid, String token, {required String itemId, required Answer answer, required String key}) => apiCall(
    () => _api.dio.post<Map<String, dynamic>>(
      '/public/activities/$aid/responses',
      data: {'item_id': itemId, 'answer': answer.toJson()},
      options: _as(token, key: key),
    ),
  );

  /// Signed in: `claimed` / `pending` / `staff` / `gone` for each token, in order.
  Future<List<String>> claim(List<String> tokens) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/me/guest-claims', data: {'guest_tokens': tokens});
    return (res.data!['results'] as List<dynamic>).cast<String>();
  });
}

final guestRepositoryProvider = Provider<GuestRepository>((ref) => GuestRepository(ref.watch(apiClientProvider)));
