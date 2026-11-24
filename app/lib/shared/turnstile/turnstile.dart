import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../l10n/gen/app_localizations.dart';
import 'turnstile_native.dart' if (dart.library.js_interop) 'turnstile_web.dart';

/// Builds the platform challenge. [onToken] gets a token, or null when it expires or fails.
typedef TurnstileBuilder = Widget Function(String siteKey, ValueChanged<String?> onToken);

/// Web: Cloudflare's script in an HtmlElementView; iOS / Android: a WebView page (A-09).
/// Tests override this with a fake that answers immediately.
final turnstileBuilderProvider = Provider<TurnstileBuilder>((ref) => platformTurnstile);

/// Turnstile challenge for login / register / resend (SDD §7 #15). Fails closed: without a site key
/// no token is ever produced and the form stays disabled. Tokens are single-use — give the field a new
/// key after a failed submit to get a fresh challenge.
class TurnstileField extends ConsumerWidget {
  const TurnstileField({super.key, required this.onToken});

  final ValueChanged<String?> onToken;

  static final _siteKeyPattern = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final siteKey = ref.watch(appConfigProvider).turnstileSiteKey;
    if (!_siteKeyPattern.hasMatch(siteKey)) {
      return Text(AppLocalizations.of(context).turnstileUnavailable, style: TextStyle(color: Theme.of(context).colorScheme.error));
    }
    return Center(child: ref.watch(turnstileBuilderProvider)(siteKey, onToken));
  }
}
