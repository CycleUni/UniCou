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
/// Each button gets the provider's credential (Apple's sheet, Google's account chooser or Google's own web button;
/// closing one is not an error) and hands it to [onCredential] with `'apple'` / `'google'`. A failure to get one goes
/// to [onError]; [onCredential] handles the failures of what it does with the credential itself.
/// [inlineGoogle] makes Google our own button (the dialogs, native) instead of Google's button.
class ProviderSignInButtons extends ConsumerStatefulWidget {
  const ProviderSignInButtons({
    super.key,
    required this.apple,
    required this.google,
    required this.busy,
    required this.onCredential,
    required this.onError,
    this.appleKey,
    this.googleKey,
    this.inlineGoogle = false,
  });

  final bool apple;
  final bool google;
  final bool busy;
  final Key? appleKey;
  final Key? googleKey;
  final bool inlineGoogle;
  final Future<void> Function(String provider, IdCredential credential) onCredential;
  final ValueChanged<Object> onError;

  @override
  ConsumerState<ProviderSignInButtons> createState() => _ProviderSignInButtonsState();
}

class _ProviderSignInButtonsState extends ConsumerState<ProviderSignInButtons> {
  bool _appleBusy = false;
  bool _googleBusy = false;

  Future<void> _apple() async {
    final getCredential = ref.read(appleCredentialProvider);
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    setState(() => _appleBusy = true);
    try {
      final credential = await getCredential(config, lang);
      if (credential != null) await widget.onCredential('apple', credential);
    } on Object catch (e) {
      widget.onError(e);
    } finally {
      if (mounted) setState(() => _appleBusy = false);
    }
  }

  Future<void> _googleInline() async {
    final getCredential = ref.read(googleCredentialProvider);
    final clientId = ref.read(appConfigProvider).googleClientId;
    setState(() => _googleBusy = true);
    try {
      // Closing the account chooser returns null: not an error, and the finally makes the button usable again.
      final credential = await getCredential(clientId);
      if (credential != null) await widget.onCredential('google', credential);
    } on Object catch (e) {
      widget.onError(e);
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.apple)
          Center(
            child: AppleSignInButton(
              key: widget.appleKey,
              label: l10n.appleSignIn,
              busy: _appleBusy,
              onPressed: widget.busy || _appleBusy ? null : _apple,
            ),
          ),
        if (widget.apple && widget.google) const SizedBox(height: 12),
        if (widget.google)
          if (widget.inlineGoogle)
            UButton.secondary(
              key: widget.googleKey,
              onPressed: widget.busy || _googleBusy ? null : _googleInline,
              icon: AppIcons.google,
              label: Text(l10n.googleSignIn),
              busy: _googleBusy,
              expand: true,
            )
          else
            GoogleSignInSection(
              busy: widget.busy,
              onCredential: (c) => widget.onCredential('google', c),
              onError: widget.onError,
              divider: false,
            ),
      ],
    );
  }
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
