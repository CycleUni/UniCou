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

/// C-AUTH-01. Success needs no navigation: the router redirects on the new auth state (to `from`).
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> with TurnstileGate<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  Object? _error;

  /// SDD §22.15: the e-mail/password form stands in for school SSO; folded away when Google is offered.
  bool _ssoOpen = false;

  @override
  void dispose() {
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
      await ref.read(sessionProvider).login(email: _email.text.trim(), password: _password.text, turnstileToken: token);
    } on Object catch (e) {
      if (!mounted) return;
      // Turnstile tokens are single-use: every failed attempt needs a fresh challenge.
      setState(() {
        _error = e;
        spendChallenge();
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
    final config = ref.watch(appConfigProvider);
    final google = googleSignInAvailable(config.googleClientId);
    final signupEnabled = config.signupEnabled;
    final ssoOpen = _ssoOpen || !google;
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
        // Social sign-in first (SDD §22.15); without it (local dev) the school form is the only way and is open.
        if (google) GoogleSignInSection(busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e), divider: false),
        if (google && !ssoOpen) ...[
          ErrorBanner(error: _error),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: Divider()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(l10n.orDivider, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              const Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('sso-open'),
            onPressed: () => setState(() => _ssoOpen = true),
            icon: const Icon(Icons.account_balance_outlined),
            label: Text(l10n.ssoSignIn),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
        ],
        if (ssoOpen) ...[
          if (google) const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.account_balance_outlined, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(child: Text(l10n.ssoSignIn, style: Theme.of(context).textTheme.titleMedium)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(l10n.ssoStandInHint, key: const ValueKey('sso-hint'), style: Theme.of(context).textTheme.bodySmall),
          ),
          AutofillGroup(
            child: Column(
              children: [
                TextField(
                  key: const ValueKey('login-email'),
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'email')),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('login-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  textInputAction: TextInputAction.go,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: l10n.fieldPassword,
                    errorText: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          turnstileField(),
          const SizedBox(height: 12),
          ErrorBanner(error: _error),
          const SizedBox(height: 12),
          SubmitButton(label: l10n.loginAction, busy: _busy || awaitingChallenge, onPressed: challengeAvailable ? _submit : null),
          const SizedBox(height: 8),
          if (signupEnabled) TextButton(onPressed: () => context.go(Routes.register), child: Text(l10n.goRegister)),
          TextButton(
            key: const ValueKey('go-forgot-password'),
            onPressed: () => context.go(Routes.resetPassword),
            child: Text(l10n.goForgotPassword),
          ),
          TextButton(onPressed: () => context.go(Routes.activate), child: Text(l10n.goResendActivation)),
        ],
      ],
    );
  }
}
