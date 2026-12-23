import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../core/config/app_config.dart';
import '../../core/config/env.dart';
import '../../core/platform/capabilities.dart';
import '../auth/id_credential.dart';
import '../ui/ui.dart';
import 'apple_script_stub.dart' if (dart.library.js_interop) 'apple_script_web.dart';

/// Opens Sign in with Apple (the system sheet on iOS, Apple's popup on the web) and returns the identity token with
/// its raw nonce and, on the first authorization only, the user's name; null when the user closes it.
/// Tests override this.
typedef AppleCredentialGetter = Future<IdCredential?> Function(AppConfig config, String languageCode);

final appleCredentialProvider = Provider<AppleCredentialGetter>((ref) => platformAppleCredential);

/// Whether this build can offer Sign in with Apple:
///  - iOS: when the server has it configured (App Store Review Guideline 4.8 needs it next to Google).
///  - Web: also needs the Services ID, at build time too (the CSP allows Apple JS only then).
///  - Android: no. Its flow is a web page that must post back to a server endpoint bouncing into the app; Android
///    users with an Apple-only account sign in on the Web App, or link Google / school SSO on iOS first.
bool appleSignInAvailable(AppConfig config) {
  if (!config.appleEnabled) return false;
  final caps = PlatformCapabilities.current();
  if (caps.isWeb) return Env.appleServicesId.isNotEmpty && config.appleServicesId.isNotEmpty;
  return caps.isIos;
}

Future<IdCredential?> platformAppleCredential(AppConfig config, String languageCode) async {
  final nonce = OidcNonce.generate();
  final web = PlatformCapabilities.current().isWeb;
  if (web) await loadAppleScript(languageCode);
  try {
    final c = await SignInWithApple.getAppleIDCredential(
      scopes: const [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
      nonce: nonce.hashed,
      webAuthenticationOptions: web
          ? WebAuthenticationOptions(clientId: config.appleServicesId, redirectUri: Uri.parse(appleWebRedirectUri()))
          : null,
    );
    final token = c.identityToken;
    if (token == null || token.isEmpty) throw StateError('Apple returned no identity token');
    return IdCredential(
      token,
      nonce: nonce.raw,
      name: appleDisplayName(c.givenName, c.familyName),
      givenName: c.givenName,
      familyName: c.familyName,
    );
  } on SignInWithAppleAuthorizationException catch (e) {
    if (e.code == AuthorizationErrorCode.canceled) return null;
    rethrow;
  } on SignInWithAppleCredentialsException catch (e) {
    // Apple JS: the user closed the popup or canceled on Apple's page.
    if (e.message.contains('popup_closed_by_user') || e.message.contains('user_cancelled_authorize')) return null;
    rethrow;
  }
}

final _cjk = RegExp(r'[぀-ヿ㐀-鿿가-힯豈-﫿]');

/// The name Apple shares on the first authorization: family name first with no space for CJK names,
/// "Ada Lovelace" otherwise; null when the user shared none.
String? appleDisplayName(String? given, String? family) {
  final g = given?.trim() ?? '';
  final f = family?.trim() ?? '';
  if (g.isEmpty && f.isEmpty) return null;
  if (_cjk.hasMatch(g) || _cjk.hasMatch(f)) return '$f$g';
  return [g, f].where((s) => s.isNotEmpty).join(' ');
}

/// Sign in with Apple button per Apple's Human Interface Guidelines: Apple's logo and title, black on a light page
/// and white on a dark one, at least 44 pt tall, the same width as the Google button next to it. Drawn here rather
/// than with the plugin's button so the title keeps the app's CJK font fallback.
class AppleSignInButton extends StatelessWidget {
  const AppleSignInButton({super.key, required this.label, required this.onPressed, this.busy = false, this.width});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  /// Defaults to [defaultWidth], the Google button's width on this platform.
  final double? width;

  static const height = 44.0;
  static double get defaultWidth => PlatformCapabilities.current().isWeb ? 300 : 320;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? Colors.white : Colors.black;
    final fg = dark ? Colors.black : Colors.white;
    final fontSize = height * 0.43; // Apple: the title is 43% of the button's height
    final enabled = onPressed != null && !busy;
    return SizedBox(
      width: width ?? defaultWidth,
      height: height,
      child: UTappable(
        onTap: enabled ? onPressed : null,
        semanticLabel: label,
        excludeChildSemantics: true,
        builder: (context, states) {
          // Apple's colors stay as they are; pressing dims the button a little, like the system one.
          final pressed = states.contains(WidgetState.pressed);
          return AnimatedOpacity(
            opacity: pressed ? 0.8 : 1,
            duration: const Duration(milliseconds: 100),
            child: DecoratedBox(
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.button)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: busy
                    ? Center(child: USpinner(size: 18, strokeWidth: 2, color: fg))
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: fontSize * 25 / 31,
                            height: fontSize,
                            child: CustomPaint(painter: AppleLogoPainter(color: fg)),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w500, letterSpacing: -0.4),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
