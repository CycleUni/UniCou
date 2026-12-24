import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../apple/apple_sign_in.dart';
import '../brand/cycleuni_mark.dart';
import '../google/google_sign_in_button.dart';
import '../ui/ui.dart';
import 'id_credential.dart';

/// The Apple + Google buttons and what they do, written once for the login page and the dialogs that make the user
/// sign in again (ReauthDialog, RebindDialog), so they look and behave the same everywhere. Apple sits above Google
/// at the same size (HIG).
///
/// With [onAccountCenter] (the web with shared accounts) they lead to CycleUni's page: it gets `'apple'` / `'google'`, or
/// null from the third button, the CycleUni account itself ([account]).
///
/// [onAccount] (the phone apps with shared accounts) adds that third button alone; Apple and Google stay the phone's own.
///
/// Otherwise each button gets the provider's credential (Apple's sheet, Google's account chooser, on the web Google's own
/// button; closing one is not an error) and hands it to [onCredential] with `'apple'` / `'google'`. A failure to get one
/// goes to [onError]; [onCredential] handles the failures of what it does with the credential itself.
class ProviderSignInButtons extends ConsumerStatefulWidget {
  const ProviderSignInButtons({
    super.key,
    required this.apple,
    required this.google,
    required this.busy,
    required this.onCredential,
    required this.onError,
    this.account = true,
    this.onAccountCenter,
    this.onAccount,
  });

  final bool apple;
  final bool google;
  final bool account;
  final bool busy;
  final ValueChanged<String?>? onAccountCenter;
  final VoidCallback? onAccount;
  final Future<void> Function(String provider, IdCredential credential) onCredential;
  final ValueChanged<Object> onError;

  @override
  ConsumerState<ProviderSignInButtons> createState() => _ProviderSignInButtonsState();
}

class _ProviderSignInButtonsState extends ConsumerState<ProviderSignInButtons> {
  bool _appleBusy = false;
  bool _googleBusy = false;

  /// Busy only until the credential is here: what follows shows itself ([ProviderSignInButtons.busy], or a dialog on top).
  Future<void> _run(String provider, ValueChanged<bool> setBusy, Future<IdCredential?> Function() get) async {
    setState(() => setBusy(true));
    IdCredential? credential;
    try {
      credential = await get();
    } on Object catch (e) {
      widget.onError(e);
    } finally {
      if (mounted) setState(() => setBusy(false));
    }
    if (credential != null) await widget.onCredential(provider, credential);
  }

  Future<void> _apple() {
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    return _run('apple', (b) => _appleBusy = b, () => ref.read(appleCredentialProvider)(config, lang));
  }

  Future<void> _googleInline() {
    final clientId = ref.read(appConfigProvider).googleClientId;
    return _run('google', (b) => _googleBusy = b, () => ref.read(googleCredentialProvider)(clientId));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final toCenter = widget.onAccountCenter;
    final buttons = toCenter != null ? _atAccountCenter(l10n, toCenter) : _here(l10n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, button) in buttons.indexed) ...[if (i > 0) const SizedBox(height: 12), button],
      ],
    );
  }

  List<Widget> _atAccountCenter(AppLocalizations l10n, ValueChanged<String?> go) => [
    if (widget.apple)
      UButton.secondary(
        key: const ValueKey('apple-button'),
        onPressed: widget.busy ? null : () => go('apple'),
        icon: AppIcons.apple,
        label: Text(l10n.appleSignIn),
        expand: true,
      ),
    if (widget.google)
      UButton.secondary(
        key: const ValueKey('google-button'),
        onPressed: widget.busy ? null : () => go('google'),
        mark: const _GoogleMark(),
        label: Text(l10n.googleSignIn),
        expand: true,
      ),
    if (widget.account) _accountButton(l10n, () => go(null)),
  ];

  Widget _accountButton(AppLocalizations l10n, VoidCallback go) => UButton(
    key: const ValueKey('account-center-button'),
    onPressed: widget.busy ? null : go,
    mark: const CycleUniMark.icon(),
    label: Text(l10n.accountSignInTitle),
    busy: widget.busy,
    expand: true,
  );

  List<Widget> _here(AppLocalizations l10n) => [
    if (widget.apple)
      Center(
        child: AppleSignInButton(
          key: const ValueKey('apple-button'),
          label: l10n.appleSignIn,
          busy: _appleBusy,
          onPressed: widget.busy || _appleBusy ? null : _apple,
        ),
      ),
    if (widget.google)
      if (googleCredentialInline)
        Center(
          child: SizedBox(
            width: AppleSignInButton.defaultWidth,
            child: UButton.secondary(
              key: const ValueKey('google-button'),
              onPressed: widget.busy || _googleBusy ? null : _googleInline,
              mark: const _GoogleMark(),
              label: Text(l10n.googleSignIn),
              busy: _googleBusy,
              expand: true,
            ),
          ),
        )
      else
        GoogleSignInSection(
          busy: widget.busy,
          onCredential: (c) => widget.onCredential('google', c),
          onError: widget.onError,
          divider: false,
        ),
    if (widget.onAccount case final go?)
      Center(
        child: SizedBox(width: AppleSignInButton.defaultWidth, child: _accountButton(l10n, go)),
      ),
  ];
}

/// The account sign-in heading above the e-mail / password form, with the CycleUni brand mark.
class SsoFormHeading extends StatelessWidget {
  const SsoFormHeading({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const CycleUniMark(size: 32),
        const SizedBox(width: 4),
        Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
      ],
    );
  }
}

/// Google's letter fills less than half of its icon: drawn larger, it is as big as the marks of the buttons around it.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => Transform.scale(scale: 1.7, child: const Icon(AppIcons.google));
}
