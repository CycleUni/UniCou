import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/turnstile/turnstile.dart';
import 'auth_repository.dart';

/// S-AUTH-01 / T-AUTH-01: sign-up with an optional teacher application (approved by an admin, A-07).
class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage({super.key});

  @override
  ConsumerState<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends ConsumerState<RegisterPage> with TurnstileGate<RegisterPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _teacher = false;
  bool _busy = false;
  bool _done = false;
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = takeChallengeToken(_submit, (e) => setState(() => _error = e));
    if (token == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authRepositoryProvider)
          .register(
            email: _email.text.trim(),
            password: _password.text,
            displayName: _name.text.trim(),
            isTeacher: _teacher,
            turnstileToken: token,
          );
      if (mounted) setState(() => _done = true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          spendChallenge();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Google sign-up: no mail round trip — the verified Google address creates the account and signs in: the ID token from the Google button goes to `POST /auth/google`.
  Future<void> _google(String credential) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).googleSignIn(credential: credential);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // SDD §22.15: e-mail sign-up is closed outside local / test; accounts come from Google (later Apple, school SSO).
    if (!ref.watch(appConfigProvider).signupEnabled) {
      return FormCard(
        title: l10n.registerTitle,
        children: [
          Text(l10n.err_auth_errSignupClosed, key: const ValueKey('signup-closed')),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
        ],
      );
    }
    if (_done) {
      return FormCard(
        title: l10n.registerDoneTitle,
        children: [
          Text(_teacher ? l10n.registerDoneTeacher : l10n.registerDone, key: const ValueKey('register-done')),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
        ],
      );
    }
    final minLen = ref.watch(appConfigProvider).passwordMinLength;
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    return FormCard(
      title: l10n.registerTitle,
      children: [
        TextField(
          key: const ValueKey('register-name'),
          controller: _name,
          enabled: !_busy,
          autofillHints: const [AutofillHints.name],
          decoration: InputDecoration(labelText: l10n.fieldDisplayName, errorText: err('display_name')),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('register-email'),
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: err('email')),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('register-password'),
          controller: _password,
          enabled: !_busy,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(labelText: l10n.fieldPassword, helperText: l10n.passwordHint(minLen), errorText: err('password')),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          key: const ValueKey('register-teacher'),
          contentPadding: EdgeInsets.zero,
          value: _teacher,
          onChanged: _busy ? null : (v) => setState(() => _teacher = v ?? false),
          title: Text(l10n.registerAsTeacher),
          subtitle: Text(l10n.registerAsTeacherHint),
        ),
        const SizedBox(height: 8),
        turnstileField(),
        const SizedBox(height: 12),
        ErrorBanner(error: _error),
        const SizedBox(height: 12),
        SubmitButton(label: l10n.registerAction, busy: _busy || awaitingChallenge, onPressed: challengeAvailable ? _submit : null),
        GoogleSignInSection(signUp: true, busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e)),
        TextButton(onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
      ],
    );
  }
}
