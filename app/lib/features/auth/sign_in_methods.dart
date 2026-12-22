import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// The ways into this account (`GET /me/identities`, SDD §22.15), read-only: re-authentication offers the
/// methods the account actually has. Linking and unlinking identities is managed in the UniAuth account
/// center, not in UniCou, so there is no write side here.
class SignInMethods {
  const SignInMethods({required this.providers, required this.hasPassword});

  factory SignInMethods.fromJson(Map<String, dynamic> j) {
    final rows = [for (final r in (j['identities'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return SignInMethods(providers: {for (final r in rows) r['provider'] as String}, hasPassword: j['has_password'] == true);
  }

  /// Linked third-party providers (`google`, `apple`).
  final Set<String> providers;

  /// School SSO (the e-mail / password sign-in).
  final bool hasPassword;
}

class SignInMethodsRepository {
  SignInMethodsRepository(this._api);
  final ApiClient _api;

  Future<SignInMethods> get() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/identities');
    return SignInMethods.fromJson(res.data ?? const {});
  });
}

final signInMethodsRepositoryProvider = Provider((ref) => SignInMethodsRepository(ref.watch(apiClientProvider)));

final signInMethodsProvider = FutureProvider.autoDispose<SignInMethods>(
  (ref) => ref.watch(signInMethodsRepositoryProvider).get(),
  retry: noRetry,
);
