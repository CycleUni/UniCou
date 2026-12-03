import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/ui/ui.dart';

/// A Google / Apple sign-in whose address belongs to an account linked to another identity of that provider: the
/// API's 409 (`auth.errGoogleAccountMismatch` / `auth.errAppleAccountMismatch`) carries a short-lived `rebind_token`,
/// the account's address and its current sign-in `methods`.
class RebindOffer {
  const RebindOffer({required this.provider, required this.token, required this.email, required this.methods});

  /// `google` or `apple`: the provider whose link would be switched.
  final String provider;
  final String token;
  final String email;
  final Set<String> methods;

  /// The offer in [e], or null when [e] is not one.
  static RebindOffer? from(Object e) {
    if (e is! AppError) return null;
    final provider = switch (e.code) {
      'auth.errGoogleAccountMismatch' => 'google',
      'auth.errAppleAccountMismatch' => 'apple',
      _ => null,
    };
    final token = e.extra['rebind_token'];
    if (provider == null || token is! String || token.isEmpty) return null;
    final methods = e.extra['methods'];
    return RebindOffer(
      provider: provider,
      token: token,
      email: e.extra['email'] is String ? e.extra['email'] as String : '',
      methods: methods is List ? methods.whereType<String>().toSet() : const {},
    );
  }
}

/// Opens [RebindDialog] for [offer]; true once the link was switched and the user is signed in.
Future<bool> showRebindDialog(BuildContext context, RebindOffer offer) async =>
    await showUDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RebindDialog(offer: offer),
    ) ??
    false;

/// 「更換綁定？」: first asks, then has the user prove the account with one of its current sign-in methods (its
/// Apple / Google account where offered on this device, or the school SSO password) — the address alone may be a
/// recycled mailbox. Success signs in (`POST /auth/rebind`); the router moves on by itself.
class RebindDialog extends ConsumerStatefulWidget {
  const RebindDialog({super.key, required this.offer});

  final RebindOffer offer;

  @override
  ConsumerState<RebindDialog> createState() => _RebindDialogState();
}

class _RebindDialogState extends ConsumerState<RebindDialog> {
  final _password = TextEditingController();
  bool _confirmed = false;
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

  Future<void> _rebind(String provider, {IdCredential? credential, String? password}) => _run(
    () => ref.read(sessionProvider).rebind(token: widget.offer.token, provider: provider, credential: credential, password: password),
  );

  Future<void> _apple() async {
    final getCredential = ref.read(appleCredentialProvider);
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    try {
      final credential = await getCredential(config, lang);
      if (credential != null) await _rebind('apple', credential: credential);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _googleInline() async {
    final getCredential = ref.read(googleCredentialProvider);
    final clientId = ref.read(appConfigProvider).googleClientId;
    try {
      final token = await getCredential(clientId);
      if (token != null) await _rebind('google', credential: token);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _sso() {
    if (_password.text.isEmpty) return Future.value();
    return _rebind('sso', password: _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final offer = widget.offer;
    final config = ref.watch(appConfigProvider);
    final google = googleSignInAvailable(config.googleClientId) && offer.methods.contains('google');
    final apple = appleSignInAvailable(config) && offer.methods.contains('apple');
    final sso = offer.methods.contains('sso');
    final none = !apple && !google && !sso;
    return UDialog(
      key: const ValueKey('rebind-dialog'),
      title: Text(l10n.rebindTitle),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(offer.provider == 'apple' ? l10n.rebindAppleBody : l10n.rebindGoogleBody, style: theme.textTheme.bodyMedium),
            if (offer.email.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(offer.email, key: const ValueKey('rebind-email'), style: theme.textTheme.bodySmall),
            ],
            if (_confirmed) ...[
              const SizedBox(height: 16),
              if (none)
                Text(key: const ValueKey('rebind-none'), l10n.rebindNoMethod, style: theme.textTheme.bodySmall)
              else ...[
                Text(l10n.rebindVerifyIntro, style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                if (apple)
                  AppleSignInButton(
                    key: const ValueKey('rebind-apple'),
                    label: l10n.appleContinue,
                    width: double.infinity,
                    onPressed: _busy ? null : _apple,
                  ),
                if (apple && (google || sso)) const SizedBox(height: 12),
                if (google)
                  googleCredentialInline
                      ? UButton.secondary(
                          key: const ValueKey('rebind-google'),
                          onPressed: _busy ? null : _googleInline,
                          icon: AppIcons.google,
                          label: Text(l10n.reauthWithGoogle),
                          expand: true,
                        )
                      : GoogleSignInSection(
                          divider: false,
                          busy: _busy,
                          onCredential: (c) => _rebind('google', credential: c),
                          onError: (e) => setState(() => _error = e),
                        ),
                if (google && sso) const SizedBox(height: 16),
                if (sso) ...[
                  Row(
                    children: [
                      Icon(AppIcons.landmark, size: 18, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Flexible(child: Text(l10n.ssoFormTitle, style: theme.textTheme.titleSmall)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  UTextField(
                    key: const ValueKey('rebind-password'),
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    autofocus: !google && !apple,
                    textInputAction: TextInputAction.go,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _sso(),
                    label: l10n.fieldPassword,
                    error: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
                  ),
                ],
              ],
            ],
            const SizedBox(height: 8),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(
          key: const ValueKey('rebind-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          label: Text(l10n.cancel),
        ),
        if (!_confirmed)
          UButton(
            key: const ValueKey('rebind-confirm'),
            onPressed: () => setState(() => _confirmed = true),
            label: Text(l10n.rebindContinue),
          )
        else if (sso)
          UButton(key: const ValueKey('rebind-sso'), busy: _busy, onPressed: _busy ? null : _sso, label: Text(l10n.reauthConfirm)),
      ],
    );
  }
}
