import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// Stateless account calls (no session involved). Sign-in flows live in SessionService.
class AuthRepository {
  AuthRepository(this._api);
  final ApiClient _api;

  /// S-AUTH-01: always 202 `pending_verification`; teacher sign-ups wait for approval (A-07).
  Future<void> register({
    required String email,
    required String password,
    required String displayName,
    required bool isTeacher,
    required String turnstileToken,
  }) => apiCall(
    () => _api.dio.post<void>(
      '/auth/register',
      data: {'email': email, 'password': password, 'display_name': displayName, 'is_teacher': isTeacher, 'turnstile_token': turnstileToken},
    ),
  );

  Future<void> verifyEmail(String token) => apiCall(() => _api.dio.post<void>('/auth/verify-email', data: {'token': token}));

  /// Never reveals whether the account exists (202 either way).
  Future<void> resendActivation({required String email, required String turnstileToken}) =>
      apiCall(() => _api.dio.post<void>('/auth/activation/resend', data: {'email': email, 'turnstile_token': turnstileToken}));

  /// C-AUTH-04: always 202 `sent_if_applicable` (never reveals whether the account exists).
  Future<void> forgotPassword({required String email, required String turnstileToken}) =>
      apiCall(() => _api.dio.post<void>('/auth/password/forgot', data: {'email': email, 'turnstile_token': turnstileToken}));

  /// C-AUTH-04: 204 and no session — the user signs in with the new password.
  Future<void> resetPassword({required String token, required String password}) =>
      apiCall(() => _api.dio.post<void>('/auth/password/reset', data: {'token': token, 'password': password}));
}

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(apiClientProvider)));
