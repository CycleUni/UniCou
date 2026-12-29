import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/providers.dart';
import '../../core/platform/capabilities.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/account_center/account_center.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/auth/passkey_offer.dart';
import '../../shared/auth/sign_in_widgets.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/school_sso/school_sso.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/page_return.dart';
import '../notice/site_notice.dart';
import 'rebind_dialog.dart';

/// C-AUTH-01: every sign-in is third-party — Google, Apple, the CycleUni account and school SSO (SDD §22.15). Apple's button has the
/// size and style of Google's above it (App Store Review Guideline 4.8; Apple's HIG asks for equal prominence). The CycleUni
/// account signs in on CycleUni's own page, in the system's browser from the apps; schools with their own sign-in (OAuth 2.0 /
/// OpenID Connect, SDD §22.20) get a button each. The e-mail / password form is for a local development server only.
/// Success needs no navigation: the router redirects on the new auth state (to `from`).
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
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

  /// iOS / Android with shared accounts: the person's CycleUni passkeys, offered by the system.
  late final PasskeyOffer _passkeys;

  /// The apps: a sign-in page is open in the browser.
  bool _inBrowser = false;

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
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerPasskeys());
  }

  /// Offered once, when the page opens.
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
    // Signed out here: the account it would offer is the last person's.
    if (center.isEmpty || ref.read(signedOutHereProvider)() || ref.read(sessionNoticeProvider) == SessionNotice.signOutOwed) return;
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
      // A sign-out the server has not heard of goes first: it leaves the mark, and later it would refuse the new sign-in.
      await ref.read(sessionProvider).beforeSignInElsewhere();
      if (!mounted) return;
      final demand = ref.read(signedOutHereProvider)() ? AccountCenterDemand.afresh : AccountCenterDemand.any;
      await ref.read(accountCenterTripProvider)(center, method: method, demand: demand);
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

  /// The apps with shared accounts: the same page in the system's browser, while this one waits.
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
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _beginAttempt();
    });
    try {
      await ref.read(sessionProvider).login(email: _email.text.trim(), password: _password.text);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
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

  /// Desktop: the browser has the sign-in, in a window of its own. Windows cannot tell that its page was closed, so there is a way to give up.
  List<Widget> _browserNote(AppLocalizations l10n) => [
    const SizedBox(height: 12),
    Text(l10n.signInInBrowser, key: const ValueKey('sign-in-in-browser'), textAlign: TextAlign.center),
    if (ref.read(platformCapabilitiesProvider).loopbackSignIn)
      UButton.quiet(key: const ValueKey('sign-in-give-up'), onPressed: cancelBrowserTrip, label: Text(l10n.cancel), expand: true),
  ];

  /// One message slot above the buttons: the latest of a sign-in error, a cancelled one and the session notice.
  List<Widget> _message(AppLocalizations l10n, SessionNotice? notice) => [
    if (_error != null) ...[
      ErrorBanner(error: _error),
      const SizedBox(height: 12),
    ] else if (_cancelled) ...[
      UNotice(key: const ValueKey('sign-in-cancelled'), liveRegion: true, message: Text(l10n.signInCancelled)),
      const SizedBox(height: 12),
    ] else if (notice != null) ...[
      UNotice(
        key: const ValueKey('session-notice'),
        liveRegion: true,
        message: Text(switch (notice) {
          SessionNotice.ended || SessionNotice.examEnded => l10n.sessionEnded,
          SessionNotice.signedOut => l10n.signedOutNotice,
          SessionNotice.signOutOwed => l10n.signOutOwedNotice,
        }),
      ),
      const SizedBox(height: 12),
    ],
  ];

  /// The App was started without a connection, so it does not know the ways to sign in.
  Future<void> _reconnect() async {
    setState(() => _busy = true);
    await ref.read(appConfigSourceProvider.notifier).reload();
    // With an answer, [_connected] has done it, and a sign-in may already be running.
    if (mounted && !ref.read(appConfigSourceProvider).reached) setState(() => _busy = false);
  }

  /// The settings are there, from [_reconnect] or late by themselves (iOS, `configForStart`): once, whichever came first.
  void _connected() {
    // Only [_reconnect] can have been busy.
    setState(() => _busy = false);
    ref.invalidate(siteStatusProvider);
    unawaited(_promptAccountCenter());
    _offerPasskeys();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final notice = ref.watch(sessionNoticeProvider);
    final config = ref.watch(appConfigProvider);
    ref.listen(appConfigSourceProvider, (before, now) {
      if (before?.reached == false && now.reached) _connected();
    });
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
    final shared = config.accountCenterUrl.isNotEmpty;
    // Shared accounts: sign in on CycleUni's own page (a full-page redirect on the web, the system's browser in the apps),
    // whatever method the account has.
    final browser = ref.watch(browserSignInProvider);
    final desktop = ref.watch(platformCapabilitiesProvider).isDesktop;
    if (shared && (browser != null || ref.watch(accountCenterRedirectProvider))) {
      return FormCard(
        title: l10n.loginTitle,
        children: [
          ..._message(l10n, notice),
          ProviderSignInButtons(
            apple: config.appleEnabled,
            google: config.googleEnabled,
            busy: _busy,
            onAccountCenter: (method) =>
                unawaited(browser != null ? _browserSignIn(browser, method) : _goAccountCenter(config.accountCenterUrl, method: method)),
            onCredential: _credential,
            onError: _failed,
          ),
          if (_inBrowser && desktop) ..._browserNote(l10n),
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
    return FormCard(
      title: l10n.loginTitle,
      children: [
        ..._message(l10n, notice),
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
        if (_inBrowser && desktop) ..._browserNote(l10n),
        if (config.passwordSignIn && thirdParty) ...[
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
        ],
        if (config.passwordSignIn) ...[
          SsoFormHeading(title: l10n.ssoFormTitle),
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
          const SizedBox(height: 16),
          SubmitButton(label: l10n.loginAction, busy: _busy, onPressed: _submit),
        ],
        if (config.registerUrl.isNotEmpty) ...[
          const SizedBox(height: 12),
          UButton.quiet(
            key: const ValueKey('go-register'),
            onPressed: () => openAccountPage(context, ref, config.registerUrl),
            label: Text(l10n.registerLink),
            expand: true,
          ),
        ],
        const SizedBox(height: 20),
        const LegalNotice(),
      ],
    );
  }
}
