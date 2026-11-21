import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Global roles (SDD §6.6).
enum GlobalRole { student, ta, teacher, admin }

GlobalRole roleFromWire(String r) => GlobalRole.values.firstWhere((v) => v.name == r, orElse: () => GlobalRole.student);

/// Who is signed in. `unknown` while the session bootstrap (M1-F02) runs.
sealed class AuthState {
  const AuthState();
}

class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class SignedOut extends AuthState {
  const SignedOut();
}

class SignedIn extends AuthState {
  const SignedIn({required this.userId, required this.role, required this.displayName});
  final String userId;
  final GlobalRole role;
  final String displayName;
}

/// Filled by the session bootstrap; routing reacts to changes.
final authStateProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthUnknown();

  void set(AuthState next) => state = next;
}
