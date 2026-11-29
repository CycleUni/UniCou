import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/turnstile/turnstile.dart';

/// C-AUTH-01. Success needs no navigation: the router redirects on the new auth state (to `from`).
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _token;
  int _challenge = 0;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = _token;
    if (token == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).login(email: _email.text.trim(), password: _password.text, turnstileToken: token);
    } on Object catch (e) {
      if (!mounted) return;
      // Turnstile tokens are single-use: every failed attempt needs a fresh challenge.
      setState(() {
        _error = e;
        _token = null;
        _challenge++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Google sign-in (UniBooks' design): the ID token from the Google button goes to `POST /auth/google`.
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
    final notice = ref.watch(sessionNoticeProvider);
    return FormCard(
      title: l10n.loginTitle,
      children: [
        if (notice != null) ...[
          Card(
            key: const ValueKey('session-notice'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(switch (notice) {
                SessionNotice.ended => l10n.sessionEnded,
                SessionNotice.signedOut => l10n.signedOutNotice,
                SessionNotice.passwordReset => l10n.passwordResetNotice,
              }),
            ),
          ),
          const SizedBox(height: 12),
        ],
        AutofillGroup(
          child: Column(
            children: [
              TextField(
                key: const ValueKey('login-email'),
                controller: _email,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'email')),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('login-password'),
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(labelText: l10n.fieldPassword, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'password')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TurnstileField(key: ValueKey('turnstile-$_challenge'), onToken: (t) => setState(() => _token = t)),
        const SizedBox(height: 12),
        ErrorBanner(error: _error),
        const SizedBox(height: 12),
        SubmitButton(label: l10n.loginAction, busy: _busy, onPressed: _token == null ? null : _submit),
        GoogleSignInSection(busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e)),
        const SizedBox(height: 8),
        TextButton(onPressed: () => context.go(Routes.register), child: Text(l10n.goRegister)),
        TextButton(
          key: const ValueKey('go-forgot-password'),
          onPressed: () => context.go(Routes.resetPassword),
          child: Text(l10n.goForgotPassword),
        ),
        TextButton(onPressed: () => context.go(Routes.activate), child: Text(l10n.goResendActivation)),
      ],
    );
  }
}
