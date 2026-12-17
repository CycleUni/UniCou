import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/account_center/account_center.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/school_sso/school_sso.dart';
import '../../shared/turnstile/turnstile.dart';
import '../../shared/ui/ui.dart';
import 'rebind_dialog.dart';

/// C-AUTH-01: every sign-in is third-party — Apple, Google and school SSO (SDD §22.15). Apple sits above Google
/// at the same size (App Store Review Guideline 4.8; Apple's HIG asks for equal prominence). Schools with their own
/// sign-in (OAuth 2.0 / OpenID Connect, SDD §22.20) get a button each below them. School SSO is the e-mail /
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

  /// Sign in with Apple is the one running (its button shows the spinner).
  bool _appleBusy = false;

  /// The school whose sign-in is running (its button shows the spinner).
  String? _schoolBusy;
  Object? _error;

  /// The school SSO form, one tap away below Apple / Google; open from the start when neither is offered.
  bool _ssoOpen = false;

  @override
  void initState() {
    super.initState();
    // Web: a school sign-in that failed comes back as /login?sso_error=<code> (a full page load).
    final ssoError = kIsWeb ? Uri.base.queryParameters['sso_error'] : null;
    if (ssoError != null) _error = AppError(code: ssoError);
    // Web, shared accounts: back from CycleUni's sign-in page with ?code&state — exchange it for the session.
    final back = takeAccountCenterReturn();
    if (back != null) {
      _busy = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _finishAccountCenter(back));
    }
  }

  Future<void> _finishAccountCenter(AccountCenterReturn back) async {
    try {
      await ref.read(sessionProvider).accountCenterSignIn(code: back.code, verifier: back.verifier, redirectUri: back.redirectUri);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Leave for the CycleUni sign-in page (web): one clear way in instead of per-provider buttons that each end up there.
  Future<void> _goAccountCenter(String center, {String? method}) async {
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    await goToAccountCenter(center, method: method);
  }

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
      _beginAttempt();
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
  Future<void> _google(IdCredential credential) async {
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    try {
      await ref.read(sessionProvider).googleSignIn(credential: credential);
    } on Object catch (e) {
      await _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sign in with Apple: the identity token (with its nonce, and the name on the first authorisation) goes to
  /// `POST /auth/apple`. Closing Apple's sheet is not an error.
  Future<void> _apple() async {
    final getCredential = ref.read(appleCredentialProvider);
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    setState(() {
      _busy = _appleBusy = true;
      _beginAttempt();
    });
    try {
      final credential = await getCredential(config, lang);
      if (credential != null) await ref.read(sessionProvider).appleSignIn(credential: credential);
    } on Object catch (e) {
      await _failed(e);
    } finally {
      if (mounted) setState(() => _busy = _appleBusy = false);
    }
  }

  /// The school's own sign-in (SDD §22.20): the web leaves for the school's page and comes back signed in; the
  /// app runs it in the system's auth browser and exchanges the code it gets back.
  Future<void> _school(SsoSchool school) async {
    final from = GoRouterState.of(context).uri.queryParameters['from'];
    setState(() {
      _busy = true;
      _schoolBusy = school.id;
      _beginAttempt();
    });
    try {
      await signInWithSchool(ref, school.id, returnTo: from);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _schoolBusy = null;
        });
      }
    }
  }

  /// A new sign-in attempt: the last error and the session notice are both out of date, so the page shows one
  /// message, the latest.
  void _beginAttempt() {
    _error = null;
    ref.read(sessionNoticeProvider.notifier).clear();
  }

  /// A failed Apple / Google sign-in. When the address's account is linked to another identity of that provider, the
  /// API offers to switch it: ask, and have the user prove the account (RebindDialog). Declining shows nothing.
  Future<void> _failed(Object e) async {
    if (!mounted) return;
    final offer = RebindOffer.from(e);
    if (offer == null) {
      setState(() => _error = e);
      return;
    }
    await showRebindDialog(context, offer);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final notice = ref.watch(sessionNoticeProvider);
    final config = ref.watch(appConfigProvider);
    final google = googleSignInAvailable(config.googleClientId);
    final apple = appleSignInAvailable(config);
    final schools = ref.watch(ssoSchoolsProvider).value ?? const <SsoSchool>[];
    final thirdParty = google || apple || schools.isNotEmpty;
    final ssoOpen = _ssoOpen || !thirdParty;
    // With UniAuth accounts the e-mail / password form signs in to the CycleUni account; sign-up and password reset
    // are its web pages.
    final shared = config.accountCenterUrl.isNotEmpty;
    // Shared accounts on the web: sign in on CycleUni's own page (full-page redirect), whatever method the account has.
    if (shared && accountCenterRedirectSupported) {
      return FormCard(
        title: l10n.loginTitle,
        children: [
          if (_error != null) ...[ErrorBanner(error: _error), const SizedBox(height: 12)],
          if (config.appleEnabled) ...[
            UButton.secondary(
              key: const ValueKey('apple-button'),
              onPressed: _busy ? null : () => _goAccountCenter(config.accountCenterUrl, method: 'apple'),
              icon: AppIcons.apple,
              label: Text(l10n.appleSignIn),
              expand: true,
            ),
            const SizedBox(height: 12),
          ],
          if (config.googleClientId.isNotEmpty) ...[
            UButton.secondary(
              key: const ValueKey('google-button'),
              onPressed: _busy ? null : () => _goAccountCenter(config.accountCenterUrl, method: 'google'),
              icon: AppIcons.google,
              label: Text(l10n.googleSignIn),
              expand: true,
            ),
            const SizedBox(height: 12),
          ],
          UButton(
            key: const ValueKey('account-center-button'),
            onPressed: _busy ? null : () => _goAccountCenter(config.accountCenterUrl),
            icon: AppIcons.landmark,
            label: Text(l10n.accountSignInTitle),
            busy: _busy,
            expand: true,
          ),
          if (config.registerUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            UButton.quiet(
              key: const ValueKey('go-register'),
              onPressed: () => openAccountPage(context, ref, config.registerUrl),
              label: Text(l10n.registerLink),
              expand: true,
            ),
          ],
        ],
      );
    }
    final canRegister = config.registerUrl.isNotEmpty;
    final canReset = ssoOpen && config.passwordResetUrl.isNotEmpty;
    return FormCard(
      title: l10n.loginTitle,
      children: [
        // One message slot above the buttons: the latest of a sign-in error and the session notice.
        if (_error != null) ...[
          ErrorBanner(error: _error),
          const SizedBox(height: 12),
        ] else if (notice != null) ...[
          UCard(
            key: const ValueKey('session-notice'),
            padding: const EdgeInsets.all(12),
            child: Text(switch (notice) {
              SessionNotice.ended || SessionNotice.examEnded => l10n.sessionEnded,
              SessionNotice.signedOut => l10n.signedOutNotice,
            }),
          ),
          const SizedBox(height: 12),
        ],
        // Apple and Google first when configured; without them the school SSO form is the only way and is open.
        if (apple)
          Center(
            child: AppleSignInButton(
              key: const ValueKey('apple-button'),
              label: l10n.appleSignIn,
              busy: _appleBusy,
              onPressed: _busy ? null : _apple,
            ),
          ),
        if (apple && google) const SizedBox(height: 12),
        if (google) GoogleSignInSection(busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e), divider: false),
        for (final school in schools) ...[
          if (apple || google || school != schools.first) const SizedBox(height: 12),
          UButton.secondary(
            key: ValueKey('school-sso-${school.id}'),
            onPressed: _busy ? null : () => _school(school),
            icon: AppIcons.graduationCap,
            label: Text(school.buttonLabel ?? l10n.schoolAccountSignIn(school.name)),
            busy: _schoolBusy == school.id,
            expand: true,
          ),
        ],
        if (thirdParty && !ssoOpen) ...[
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
            label: Text(shared ? l10n.accountSignInTitle : l10n.ssoSignIn),
            expand: true,
          ),
        ],
        if (ssoOpen) ...[
          if (thirdParty) const SizedBox(height: 16),
          Row(
            children: [
              Icon(AppIcons.landmark, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(child: Text(shared ? l10n.accountSignInTitle : l10n.ssoFormTitle, style: Theme.of(context).textTheme.titleMedium)),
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
          if (canReset)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: UButton.quiet(
                key: const ValueKey('go-forgot-password'),
                onPressed: () => openAccountPage(context, ref, config.passwordResetUrl),
                label: Text(l10n.forgotPasswordLink),
              ),
            ),
          const SizedBox(height: 16),
          turnstileField(),
          const SizedBox(height: 12),
          SubmitButton(label: l10n.loginAction, busy: _busy || awaitingChallenge, onPressed: challengeAvailable ? _submit : null),
        ],
        if (canRegister) ...[
          const SizedBox(height: 12),
          UButton.quiet(
            key: const ValueKey('go-register'),
            onPressed: () => openAccountPage(context, ref, config.registerUrl),
            label: Text(l10n.registerLink),
            expand: true,
          ),
        ],
        if (canRegister || canReset) ...[
          const SizedBox(height: 4),
          Text(
            l10n.accountPagesHint,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 20),
        const LegalNotice(),
      ],
    );
  }
}
