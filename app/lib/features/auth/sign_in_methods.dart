import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// The ways into this account (`GET /me/identities`, SDD §22.15), read-only: re-authentication offers the
/// methods the account actually has. Linking and unlinking identities is managed in the UniAuth account
/// center, not in UniCou, so there is no write side here.
class SignInMethods {
  const SignInMethods({required this.providers, required this.hasPassword, this.schoolPasswordEmail});

  factory SignInMethods.fromJson(Map<String, dynamic> j) {
    final rows = [for (final r in (j['identities'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(r as Map)];
    final school = j['school_password'] as Map?;
    return SignInMethods(
      providers: {for (final r in rows) r['provider'] as String},
      hasPassword: j['has_password'] == true,
      schoolPasswordEmail: school == null ? null : school['email'] as String? ?? '',
    );
  }

  /// Linked third-party providers (`google`, `apple`).
  final Set<String> providers;

  /// School SSO (the e-mail / password sign-in).
  final bool hasPassword;

  /// Shared accounts, no CycleUni password: the school account whose password confirms the person instead (empty when the
  /// school gave no address); null when there is none.
  final String? schoolPasswordEmail;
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
