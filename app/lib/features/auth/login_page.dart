import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/capabilities.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/account_center/account_center.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/auth/passkey_offer.dart';
import '../../shared/auth/sign_in_widgets.dart';
import '../../shared/brand/cycleuni_mark.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/school_sso/school_sso.dart';
import '../../shared/turnstile/turnstile.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/page_return.dart';
import '../notice/site_notice.dart';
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
  final _emailFocus = FocusNode();
  bool _busy = false;

  /// The school whose sign-in is running (its button shows the spinner).
  String? _schoolBusy;
  Object? _error;

  /// Leaving for a full-page sign-in redirect (CycleUni's page, or a school's on the web): the busy state stays
  /// until the page unloads, and is cleared if the browser brings this page back instead (Back / cancel there).
  bool _leaving = false;

  /// The last redirect sign-in was cancelled or backed out of; shown until the next attempt starts.
  bool _cancelled = false;
  void Function()? _stopPageReturn;

  /// The browser's chooser showing the CycleUni account (web, where the browser has one).
  AccountCenterPrompt? _prompt;

  /// iOS / Android with shared accounts: the person's CycleUni passkeys, suggested by the system.
  late final PasskeyOffer _passkeys;

  /// Desktop apps: a sign-in page is open in the browser (this page says so and offers to give up).
  bool _inBrowser = false;

  /// The school SSO form, one tap away below Apple / Google; open from the start when neither is offered.
  bool _ssoOpen = false;

  @override
  void initState() {
    super.initState();
    _passkeys = PasskeyOffer(
      system: ref.read(passkeySystemProvider),
      platform: ref.read(platformCapabilitiesProvider),
      challenge: ref.read(sessionProvider).passkeyChallenge,
      picked: (id, response) => unawaited(_passkey(id, response)),
    );
    // Web: a school sign-in that failed comes back as /login?sso_error=<code> (a full page load).
    final ssoError = kIsWeb ? Uri.base.queryParameters['sso_error'] : null;
    if (ssoError != null) _error = AppError(code: ssoError);
    // Web: cancelling on CycleUni's sign-in page comes back as /login?error=access_denied (OAuth); any other
    // error there is shown as a failed sign-in. Either way the page is usable again, never left busy.
    final oauthError = kIsWeb ? Uri.base.queryParameters['error'] : null;
    if (oauthError == 'access_denied') {
      _cancelled = true;
    } else if (oauthError != null) {
      _error = AppError(code: oauthError);
    }
    // Back from a full-page redirect sign-in, restored from the browser's back/forward cache with the busy
    // state it left with: clear it so the page can be used again.
    _stopPageReturn = onPageRestored(_onPageRestored);
    // Web, shared accounts: back from CycleUni's sign-in page with ?code&state — exchange it for the session.
    final back = takeAccountCenterReturn();
    if (back != null) {
      _busy = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _finishAccountCenter(back));
    } else if (_error == null && !_cancelled) {
      // Not on top of a message about the attempt that just ended.
      unawaited(_promptAccountCenter());
    }
    _emailFocus.addListener(() {
      if (_emailFocus.hasFocus) _offerPasskeys();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerPasskeys());
  }

  /// Offered from the moment the page opens; on iOS again whenever the e-mail field gets the focus, because another
  /// sign-in (Apple's sheet, a failed attempt) ends the offer.
  void _offerPasskeys() {
    if (mounted && !_busy && ref.read(appConfigProvider).accountCenterUrl.isNotEmpty) _passkeys.start();
  }

  Future<void> _passkey(String challengeId, Map<String, dynamic> response) async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    try {
      await ref.read(sessionProvider).passkeySignIn(challengeId: challengeId, response: response);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Show who is signed in at CycleUni, to continue with one click. Whatever comes of it, the buttons stay usable.
  Future<void> _promptAccountCenter() async {
    final center = ref.read(appConfigProvider).accountCenterUrl;
    if (center.isEmpty) return;
    final prompt = _prompt = ref.read(accountCenterPromptProvider)(center);
    final chosen = await prompt?.result;
    if (chosen == null || !mounted || _busy || _prompt != prompt) return;
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    await _finishAccountCenter(chosen);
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

  /// The browser restored this page after a redirect sign-in was backed out of: no longer busy, and say so.
  void _onPageRestored() {
    if (!mounted || !_leaving) return;
    setState(() {
      _leaving = false;
      _busy = false;
      _schoolBusy = null;
      _cancelled = true;
    });
  }

  /// Leave for the CycleUni sign-in page (web): one clear way in instead of per-provider buttons that each end up there.
  /// The busy state is deliberately not cleared on success: the page is unloading, and [_onPageRestored] clears
  /// it if the user comes back instead of signing in.
  Future<void> _goAccountCenter(String center, {String? method}) async {
    setState(() {
      _busy = true;
      _leaving = true;
      _beginAttempt();
    });
    try {
      await goToAccountCenter(center, method: method);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _leaving = false;
          _error = e;
        });
      }
    }
  }

  /// Desktop apps with shared accounts: the same page in the system's browser, while this one waits.
  Future<void> _browserSignIn(AccountCenterSignIn signIn, String? method) => _inBrowserTrip(() async {
    final done = await signIn(ref.read(sessionProvider), method: method);
    if (!done && mounted) setState(() => _cancelled = true);
  });

  Future<void> _inBrowserTrip(Future<void> Function() trip) async {
    setState(() {
      _busy = true;
      _inBrowser = true;
      _beginAttempt();
    });
    try {
      await trip();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _inBrowser = false;
          _schoolBusy = null;
        });
      }
    }
  }

  @override
  void dispose() {
    if (_inBrowser) cancelBrowserTrip();
    _prompt?.cancel();
    _passkeys.stop();
    _stopPageReturn?.call();
    _emailFocus.dispose();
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

  /// Apple / Google sign-in (UniBooks' design): the identity / ID token from the buttons goes to `POST /auth/apple`
  /// or `POST /auth/google`.
  Future<void> _credential(String provider, IdCredential credential) async {
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    try {
      final session = ref.read(sessionProvider);
      await (provider == 'apple' ? session.appleSignIn(credential: credential) : session.googleSignIn(credential: credential));
    } on Object catch (e) {
      await _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The school's own sign-in (SDD §22.20): the web leaves for the school's page and comes back signed in; the
  /// app runs it in the system's auth browser and exchanges the code it gets back.
  Future<void> _school(SsoSchool school) async {
    if (ref.read(platformCapabilitiesProvider).isDesktop) {
      _schoolBusy = school.id;
      return _inBrowserTrip(() => signInWithSchool(ref, school.id));
    }
    final from = GoRouterState.of(context).uri.queryParameters['from'];
    setState(() {
      _busy = true;
      _schoolBusy = school.id;
      // On the web this leaves the page (see _goAccountCenter); in the app the auth browser returns through
      // the future below, closing it included, and the finally clears the busy state.
      _leaving = kIsWeb;
      _beginAttempt();
    });
    try {
      await signInWithSchool(ref, school.id, returnTo: from);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _leaving = false;
          _error = e;
        });
      }
    } finally {
      if (mounted && !_leaving) {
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
    _prompt?.cancel();
    _prompt = null;
    _passkeys.stop();
    _error = null;
    _cancelled = false;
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

  /// While the browser has the sign-in. Windows cannot tell that its page was closed, so there is a way to give up.
  List<Widget> _browserNote(AppLocalizations l10n) => [
    const SizedBox(height: 12),
    Text(l10n.signInInBrowser, key: const ValueKey('sign-in-in-browser'), textAlign: TextAlign.center),
    if (ref.read(platformCapabilitiesProvider).loopbackSignIn)
      UButton.quiet(key: const ValueKey('sign-in-give-up'), onPressed: cancelBrowserTrip, label: Text(l10n.cancel), expand: true),
  ];

  /// The App was started without a connection, so it does not know the ways to sign in.
  Future<void> _reconnect() async {
    setState(() => _busy = true);
    final reached = await ref.read(appConfigSourceProvider.notifier).reload();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!reached) return;
    ref.invalidate(siteStatusProvider);
    unawaited(_promptAccountCenter());
    _offerPasskeys();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final notice = ref.watch(sessionNoticeProvider);
    final config = ref.watch(appConfigProvider);
    if (!config.reached) {
      return FormCard(
        title: l10n.loginTitle,
        children: [
          const ErrorBanner(error: AppError.network()),
          const SizedBox(height: 12),
          SubmitButton(label: l10n.retry, busy: _busy, onPressed: _reconnect),
        ],
      );
    }
    final google = googleSignInAvailable(config.googleClientId);
    final apple = appleSignInAvailable(config);
    final schools = ref.watch(ssoSchoolsProvider).value ?? const <SsoSchool>[];
    final thirdParty = google || apple || schools.isNotEmpty;
    final ssoOpen = _ssoOpen || !thirdParty;
    // With UniAuth accounts the e-mail / password form signs in to the CycleUni account; sign-up and password reset
    // are its web pages.
    final shared = config.accountCenterUrl.isNotEmpty;
    // Shared accounts on the web and the desktop apps: sign in on CycleUni's own page (a full-page redirect, or the
    // system's browser), whatever method the account has.
    final desktop = ref.watch(desktopSignInProvider);
    if (shared && (desktop != null || ref.watch(accountCenterRedirectProvider))) {
      return FormCard(
        title: l10n.loginTitle,
        children: [
          if (_error != null) ...[ErrorBanner(error: _error), const SizedBox(height: 12)],
          if (_error == null && _cancelled) ...[
            UCard(key: const ValueKey('sign-in-cancelled'), padding: const EdgeInsets.all(12), child: Text(l10n.signInCancelled)),
            const SizedBox(height: 12),
          ],
          ProviderSignInButtons(
            apple: config.appleEnabled,
            google: config.googleClientId.isNotEmpty,
            busy: _busy,
            onAccountCenter: (method) =>
                unawaited(desktop != null ? _browserSignIn(desktop, method) : _goAccountCenter(config.accountCenterUrl, method: method)),
            onCredential: _credential,
            onError: _failed,
          ),
          if (_inBrowser) ..._browserNote(l10n),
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
        ] else if (_cancelled) ...[
          UCard(key: const ValueKey('sign-in-cancelled'), padding: const EdgeInsets.all(12), child: Text(l10n.signInCancelled)),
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
        ProviderSignInButtons(apple: apple, google: google, busy: _busy, onCredential: _credential, onError: _failed),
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
        if (_inBrowser) ..._browserNote(l10n),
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
            onPressed: () {
              setState(() => _ssoOpen = true);
              // The keyboard is where iOS suggests the passkey, so it opens with the form.
              if (shared) _emailFocus.requestFocus();
            },
            icon: shared ? null : AppIcons.landmark,
            mark: shared ? const CycleUniMark.icon() : null,
            label: Text(shared ? l10n.accountSignInTitle : l10n.ssoSignIn),
            expand: true,
          ),
        ],
        if (ssoOpen) ...[
          if (thirdParty) const SizedBox(height: 16),
          SsoFormHeading(title: shared ? l10n.accountSignInTitle : l10n.ssoFormTitle),
          const SizedBox(height: 12),
          AutofillGroup(
            child: Column(
              children: [
                UTextField(
                  key: const ValueKey('login-email'),
                  controller: _email,
                  focusNode: _emailFocus,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  // The first is what iOS goes by: it suggests passkeys and saved accounts for a user name only.
                  autofillHints: const [AutofillHints.username, AutofillHints.email],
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
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 20),
        const LegalNotice(),
      ],
    );
  }
}
