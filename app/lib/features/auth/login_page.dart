import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/turnstile/turnstile.dart';
import '../../shared/ui/ui.dart';

/// C-AUTH-01: every sign-in is third-party — Google, Apple and school SSO (SDD §22.15). School SSO is the e-mail /
/// password form, signed in inline on this page (no redirect). Success needs no navigation: the router redirects on the new auth state (to `from`).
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

  /// The school SSO form, one tap away below Google; open from the start when Google is not offered.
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
    final ssoOpen = _ssoOpen || !google;
    return FormCard(
      title: l10n.loginTitle,
      children: [
        if (notice != null) ...[
          UCard(
            key: const ValueKey('session-notice'),
            padding: const EdgeInsets.all(12),
            child: Text(switch (notice) {
              SessionNotice.ended => l10n.sessionEnded,
              SessionNotice.signedOut => l10n.signedOutNotice,
            }),
          ),
          const SizedBox(height: 12),
        ],
        // Google first when configured; without it the school SSO form is the only way and is open.
        if (google) GoogleSignInSection(busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e), divider: false),
        if (google && !ssoOpen) ...[
          ErrorBanner(error: _error),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: RuleDivider(height: 16)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(l10n.orDivider, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
              const Expanded(child: RuleDivider(height: 16)),
            ],
          ),
          const SizedBox(height: 12),
          UButton.secondary(
            key: const ValueKey('sso-open'),
            onPressed: () => setState(() => _ssoOpen = true),
            icon: AppIcons.landmark,
            label: Text(l10n.ssoSignIn),
            expand: true,
          ),
        ],
        if (ssoOpen) ...[
          if (google) const SizedBox(height: 16),
          Row(
            children: [
              Icon(AppIcons.landmark, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(child: Text(l10n.ssoFormTitle, style: Theme.of(context).textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 12),
          AutofillGroup(
            child: Column(
              children: [
                UTextField(
                  key: const ValueKey('login-email'),
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  label: l10n.fieldEmail,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'email'),
                ),
                const SizedBox(height: 12),
                UTextField(
                  key: const ValueKey('login-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  textInputAction: TextInputAction.go,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _submit(),
                  label: l10n.fieldPassword,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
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
        ],
        const SizedBox(height: 24),
        const LegalLinks(),
      ],
    );
  }
}
