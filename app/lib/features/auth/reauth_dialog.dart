import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/router.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/account_center/account_center.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/auth/passkeys.dart';
import '../../shared/auth/sign_in_widgets.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/school_sso/school_sso.dart';
import '../../shared/ui/ui.dart';
import 'passkeys_section.dart';
import 'sign_in_methods.dart';

/// Asks the user to prove who they are again; true once the session was renewed.
typedef ReauthPrompt = Future<bool> Function();

/// Called by the API client on 401 `auth.errRecentSignInRequired`: the dialog opens over whatever page is in
/// front, and the action that needed it is sent again after a successful check (ReauthInterceptor).
final reauthPromptProvider = Provider<ReauthPrompt>(
  (ref) => () async {
    final context = ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    final ok = await showUDialog<bool>(context: context, barrierDismissible: false, builder: (_) => const ReauthDialog());
    return ok ?? false;
  },
);

/// "Confirm your identity": Apple or Google (when linked and offered on this device), the account's password, or, for a
/// person with none, the password of a school account that CycleUni can check. None → sign out and back in is the only way.
class ReauthDialog extends ConsumerStatefulWidget {
  const ReauthDialog({super.key});

  @override
  ConsumerState<ReauthDialog> createState() => _ReauthDialogState();
}

class _ReauthDialogState extends ConsumerState<ReauthDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  Object? _error;
  AccountCenterWindow? _window;
  bool _blocked = false;

  /// The apps: CycleUni's page is open in the system's browser.
  bool _inBrowser = false;

  @override
  void dispose() {
    if (_inBrowser) cancelBrowserTrip();
    _window?.cancel();
    _password.dispose();
    super.dispose();
  }

  /// [action] answers false when the person gave it up: the dialog stays.
  Future<void> _run(Future<bool> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _blocked = false;
    });
    try {
      final done = await action();
      if (done && mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _credential(String provider, IdCredential credential) =>
      _run(() => ref.read(sessionProvider).reauthenticate(provider: provider, credential: credential).then((_) => true));

  /// The apps with shared accounts: CycleUni's page in the system's browser, over this dialog.
  Future<void> _browser(AccountCenterSignIn reauth, String? method) async {
    _inBrowser = true;
    await _run(() => reauth(ref.read(sessionProvider), method: method));
    if (mounted) setState(() => _inBrowser = false);
  }

  /// CycleUni's page in its own window (the web with shared accounts), so the action waiting behind this dialog is kept.
  /// The dialog stays usable meanwhile: that the window was simply closed cannot be told.
  Future<void> _accountCenter(String center, String? method) async {
    _window?.cancel();
    final opened = _window = ref.read(accountCenterWindowProvider)(center, method: method);
    setState(() {
      _error = null;
      _blocked = opened == null;
    });
    final back = await opened?.result;
    if (back == null || !mounted || _busy || _window != opened) return;
    await _run(
      () => ref
          .read(sessionProvider)
          .reauthenticateAtAccountCenter(code: back.code, verifier: back.verifier, redirectUri: back.redirectUri)
          .then((_) => true),
    );
  }

  /// The system's or the browser's own sheet, on a challenge for this account.
  Future<void> _passkey() => _run(() async {
    final session = ref.read(sessionProvider);
    final device = ref.read(passkeyDeviceProvider);
    final asked = await session.passkeyReauthChallenge();
    final response = await device.get(asked.options);
    if (response == null) return false;
    await session.reauthenticateWithPasskey(challengeId: asked.id, response: response);
    return true;
  });

  Future<void> _sso() {
    if (_password.text.isEmpty) return Future.value();
    return _run(() => ref.read(sessionProvider).reauthenticate(provider: 'sso', password: _password.text).then((_) => true));
  }

  Future<void> _signOut() async {
    Navigator.of(context).pop(false);
    await ref.read(sessionProvider).logout();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final methods = ref.watch(signInMethodsProvider);
    final me = ref.watch(authStateProvider);
    final email = me is SignedIn ? me.email : '';
    final config = ref.watch(appConfigProvider);
    // Like the login page: with shared accounts it is CycleUni's page, in a window on the web and the system's browser in the apps.
    final browser = ref.watch(browserReauthProvider);
    final center = config.accountCenterUrl.isNotEmpty && (browser != null || ref.watch(accountCenterRedirectProvider));
    final googleReady = center ? config.googleEnabled : googleSignInAvailable(config.googleClientId);
    final appleReady = center ? config.appleEnabled : appleSignInAvailable(config);
    final m = methods.value;
    final google = googleReady && (m?.providers.contains('google') ?? false);
    final apple = appleReady && (m?.providers.contains('apple') ?? false);
    final school = m?.schoolPasswordEmail;
    // The same field for both: UniAuth asks the school when the account has no password of its own.
    final sso = (m?.hasPassword ?? false) || school != null;
    // Offered to an account that has one, on a device that can use it.
    final able = ref.watch(passkeyAvailableProvider);
    final own = (able.value ?? false) ? ref.watch(passkeysProvider) : null;
    final passkey = own?.value?.isNotEmpty ?? false;
    // Not waiting for the device's answer: the other ways work meanwhile, and this button appears when it comes.
    final loading = methods.isLoading || (own != null && own.isLoading);
    // The password has its field below; the page is for an account without one, or one whose password (or passkey, here)
    // is not enough.
    final error = _error;
    final account =
        center &&
        ((!sso && !passkey) ||
            (error is AppError && (error.code == 'auth.errSecondFactorRequired' || error.code == PasskeyDevice.unavailable)));
    final buttons = apple || google || account || passkey;
    return UDialog(
      key: const ValueKey('reauth-dialog'),
      title: Text(l10n.reauthTitle),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.reauthIntro, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            if (loading)
              const Center(child: USpinner())
            else if (methods.hasError)
              ErrorBanner(error: methods.error, onRetry: () => ref.invalidate(signInMethodsProvider))
            else if (!buttons && !sso)
              Text(key: const ValueKey('reauth-none'), l10n.reauthNoMethod, style: theme.textTheme.bodyMedium)
            else ...[
              ProviderSignInButtons(
                apple: apple,
                google: google,
                account: account,
                onAccountCenter: center
                    ? (method) => browser != null ? _browser(browser, method) : _accountCenter(config.accountCenterUrl, method)
                    : null,
                busy: _busy,
                onCredential: _credential,
                onError: (e) => setState(() => _error = e),
              ),
              if (passkey) ...[
                if (apple || google || account) const SizedBox(height: 8),
                UButton.secondary(
                  key: const ValueKey('reauth-passkey'),
                  icon: AppIcons.keyRound,
                  iconAtStart: true,
                  expand: true,
                  onPressed: _busy ? null : _passkey,
                  label: Text(l10n.reauthPasskey),
                ),
              ],
              if (buttons && sso) const SizedBox(height: 16),
              if (sso) ...[
                // With shared accounts it is the CycleUni password, not a school one; the school one says so on its field.
                if (school == null) ...[
                  SsoFormHeading(title: config.accountCenterUrl.isEmpty ? l10n.ssoFormTitle : l10n.accountSignInTitle),
                  const SizedBox(height: 12),
                ],
                Text(
                  school == null || school.isEmpty ? email : school,
                  key: const ValueKey('reauth-email'),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                UTextField(
                  key: const ValueKey('reauth-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  autofocus: !buttons,
                  textInputAction: TextInputAction.go,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _sso(),
                  label: school == null ? l10n.fieldPassword : l10n.reauthSchoolPassword,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
                ),
              ],
            ],
            const SizedBox(height: 8),
            if (_blocked) Text(l10n.accountWindowBlocked, key: const ValueKey('reauth-blocked'), style: theme.textTheme.bodyMedium),
            if (ErrorBanner.shows(_error)) ErrorBanner(error: _error),
          ],
        ),
      ),
      // Cancel and the password's Verify share the action row (Google verifies from its own button above).
      actions: [
        if (!loading && !buttons && !sso)
          UButton.quiet(key: const ValueKey('reauth-sign-out'), onPressed: _signOut, label: Text(l10n.signInAgain)),
        UButton.quiet(
          key: const ValueKey('reauth-cancel'),
          // Windows cannot tell that the browser's page was closed, so this must work then: closing the dialog gives the trip up.
          onPressed: _busy && !_inBrowser ? null : () => Navigator.of(context).pop(false),
          label: Text(l10n.cancel),
        ),
        if (sso) UButton(key: const ValueKey('reauth-sso'), busy: _busy, onPressed: _busy ? null : _sso, label: Text(l10n.reauthConfirm)),
      ],
    );
  }
}
