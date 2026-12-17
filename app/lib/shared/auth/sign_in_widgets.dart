import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../apple/apple_sign_in.dart';
import '../google/google_sign_in_button.dart';
import '../ui/ui.dart';
import 'id_credential.dart';

/// The Apple + Google buttons, drawn once for the login page and the dialogs that make the user sign in again
/// (ReauthDialog, RebindDialog), so they look the same everywhere. Apple sits above Google at the same size (HIG).
///
/// With [onGoogleTap] (the dialogs, native) Google is our own button that starts the account chooser; without it
/// Google draws its own button and hands the ID token to [onGoogleCredential].
class ProviderSignInButtons extends StatelessWidget {
  const ProviderSignInButtons({
    super.key,
    required this.apple,
    required this.google,
    required this.busy,
    required this.onError,
    this.appleKey,
    this.googleKey,
    this.appleBusy = false,
    this.onApple,
    this.onGoogleTap,
    this.onGoogleCredential,
  });

  final bool apple;
  final bool google;
  final bool busy;
  final bool appleBusy;
  final Key? appleKey;
  final Key? googleKey;
  final VoidCallback? onApple;
  final VoidCallback? onGoogleTap;
  final ValueChanged<IdCredential>? onGoogleCredential;
  final ValueChanged<Object> onError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apple)
          Center(
            child: AppleSignInButton(key: appleKey, label: l10n.appleSignIn, busy: appleBusy, onPressed: busy ? null : onApple),
          ),
        if (apple && google) const SizedBox(height: 12),
        if (google)
          if (onGoogleTap != null)
            UButton.secondary(
              key: googleKey,
              onPressed: busy ? null : onGoogleTap,
              icon: AppIcons.google,
              label: Text(l10n.googleSignIn),
              expand: true,
            )
          else
            GoogleSignInSection(busy: busy, onCredential: onGoogleCredential ?? (_) {}, onError: onError, divider: false),
      ],
    );
  }
}

/// The 「校園 SSO / CycleUni 帳號」 heading above the e-mail / password form.
class SsoFormHeading extends StatelessWidget {
  const SsoFormHeading({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(AppIcons.landmark, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
      ],
    );
  }
}
