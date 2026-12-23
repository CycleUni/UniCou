import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/config/env.dart';
import '../../core/platform/capabilities.dart';
import '../../l10n/gen/app_localizations.dart';
import '../auth/id_credential.dart';
import '../paper/rule_divider.dart';
import 'google_native.dart' if (dart.library.js_interop) 'google_web.dart';

/// Builds the platform's Google button. [onCredential] gets a Google ID token (with its nonce); [onError] a failure
/// that is not the user closing the account chooser.
typedef GoogleButtonBuilder = Widget Function(
  String clientId, {
  required ValueChanged<IdCredential> onCredential,
  required ValueChanged<Object> onError,
});

/// Web: Google Identity Services draws its own button (HtmlElementView); iOS / Android: google_sign_in.
/// Tests override this with a fake.
final googleButtonBuilderProvider = Provider<GoogleButtonBuilder>((ref) => platformGoogleButton);

/// Opens Google's account chooser and returns an ID token (null when the user closes it). Native only: on the web
/// sign-in starts from the Google button ([googleCredentialInline] is false there). Tests override this.
typedef GoogleCredentialGetter = Future<IdCredential?> Function(String clientId);

final googleCredentialProvider = Provider<GoogleCredentialGetter>((ref) => platformGoogleCredential);

/// Whether a plain button of ours can start Google sign-in (iOS / Android), rather than Google's own web button.
bool get googleCredentialInline => PlatformCapabilities.current().inlineIdProviderButtons;

/// Whether this build can offer Google sign-in: a client id from /config, and on iOS the iOS client id too.
bool googleSignInAvailable(String clientId) {
  if (clientId.isEmpty) return false;
  // The Web build's CSP allows Google Identity Services only when the build had a client id (tool/gen_headers.dart),
  // so a client id that /config adds later must not show a button whose script would be blocked.
  final caps = PlatformCapabilities.current();
  if (caps.isWeb && Env.googleClientId.isEmpty) return false;
  // Desktop apps sign in on CycleUni's page (desktopSignInProvider): no OAuth client is set up for them.
  if (caps.isDesktop) return false;
  if (caps.isIos && Env.googleIosClientId.isEmpty) return false;
  return true;
}

/// "or" divider + the Google button (UniBooks' sign-in design). Nothing at all when Google sign-in is off.
class GoogleSignInSection extends ConsumerWidget {
  const GoogleSignInSection({super.key, required this.onCredential, required this.onError, this.busy = false, this.divider = true});

  /// The "or" divider above the button (off when Google is the first option on the page).
  final bool divider;

  final ValueChanged<IdCredential> onCredential;
  final ValueChanged<Object> onError;

  /// While the API call runs: the button is covered and ignores taps.
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clientId = ref.watch(appConfigProvider).googleClientId;
    if (!googleSignInAvailable(clientId)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      key: const ValueKey('google-sign-in'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (divider) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: RuleDivider()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(l10n.orDivider, style: TextStyle(color: muted)),
              ),
              const Expanded(child: RuleDivider()),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Center(
          child: AbsorbPointer(
            absorbing: busy,
            child: AnimatedOpacity(
              opacity: busy ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: ref.watch(googleButtonBuilderProvider)(clientId, onCredential: onCredential, onError: onError),
            ),
          ),
        ),
      ],
    );
  }
}
