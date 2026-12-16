import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/router.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/ui/ui.dart';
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

/// 「確認身分」: Apple or Google (when linked and offered on this device) or the school SSO password. None → sign out
/// and back in is the only way.
class ReauthDialog extends ConsumerStatefulWidget {
  const ReauthDialog({super.key});

  @override
  ConsumerState<ReauthDialog> createState() => _ReauthDialogState();
}

class _ReauthDialogState extends ConsumerState<ReauthDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google(IdCredential credential) =>
      _run(() => ref.read(sessionProvider).reauthenticate(provider: 'google', credential: credential));

  Future<void> _apple() async {
    final getCredential = ref.read(appleCredentialProvider);
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    try {
      final credential = await getCredential(config, lang);
      if (credential != null) await _run(() => ref.read(sessionProvider).reauthenticate(provider: 'apple', credential: credential));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _googleInline() async {
    final getCredential = ref.read(googleCredentialProvider);
    final clientId = ref.read(appConfigProvider).googleClientId;
    try {
      final token = await getCredential(clientId);
      if (token != null) await _google(token);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _sso() {
    if (_password.text.isEmpty) return Future.value();
    return _run(() => ref.read(sessionProvider).reauthenticate(provider: 'sso', password: _password.text));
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
    final googleReady = googleSignInAvailable(config.googleClientId);
    final m = methods.value;
    final google = googleReady && (m?.providers.contains('google') ?? false);
    final apple = appleSignInAvailable(config) && (m?.providers.contains('apple') ?? false);
    final sso = m?.hasPassword ?? false;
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
            if (methods.isLoading)
              const Center(child: USpinner())
            else if (methods.hasError)
              ErrorBanner(error: methods.error)
            else if (!apple && !google && !sso)
              Text(key: const ValueKey('reauth-none'), l10n.reauthNoMethod, style: theme.textTheme.bodySmall)
            else ...[
              if (apple)
                AppleSignInButton(
                  key: const ValueKey('reauth-apple'),
                  label: l10n.appleContinue,
                  width: double.infinity,
                  onPressed: _busy ? null : _apple,
                ),
              if (apple && (google || sso)) const SizedBox(height: 12),
              if (google)
                googleCredentialInline
                    ? UButton.secondary(
                        key: const ValueKey('reauth-google'),
                        onPressed: _busy ? null : _googleInline,
                        icon: AppIcons.google,
                        label: Text(l10n.reauthWithGoogle),
                        expand: true,
                      )
                    : GoogleSignInSection(divider: false, busy: _busy, onCredential: _google, onError: (e) => setState(() => _error = e)),
              if (google && sso) const SizedBox(height: 16),
              if (sso) ...[
                Row(
                  children: [
                    Icon(AppIcons.landmark, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        // With shared accounts it is the CycleUni password, not a school one.
                        config.accountCenterUrl.isEmpty ? l10n.ssoFormTitle : l10n.accountSignInTitle,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(email, key: const ValueKey('reauth-email'), style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                UTextField(
                  key: const ValueKey('reauth-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  autofocus: !google,
                  textInputAction: TextInputAction.go,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _sso(),
                  label: l10n.fieldPassword,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
                ),
              ],
            ],
            const SizedBox(height: 8),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      // 取消 and the password's 驗證 share the action row (Google verifies from its own button above).
      actions: [
        if (!methods.isLoading && !apple && !google && !sso)
          UButton.quiet(key: const ValueKey('reauth-sign-out'), onPressed: _signOut, label: Text(l10n.signInAgain)),
        UButton.quiet(
          key: const ValueKey('reauth-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          label: Text(l10n.cancel),
        ),
        if (sso) UButton(key: const ValueKey('reauth-sso'), busy: _busy, onPressed: _busy ? null : _sso, label: Text(l10n.reauthConfirm)),
      ],
    );
  }
}
