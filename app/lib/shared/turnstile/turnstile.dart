import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../l10n/gen/app_localizations.dart';
import 'turnstile_native.dart' if (dart.library.js_interop) 'turnstile_web.dart';

/// Builds the platform challenge. [onToken] gets a token, or null when it expires or fails.
typedef TurnstileBuilder = Widget Function(String siteKey, ValueChanged<String?> onToken);

/// Web: Cloudflare's script in an HtmlElementView; iOS / Android: a WebView page (A-09).
/// Tests override this with a fake that answers immediately.
final turnstileBuilderProvider = Provider<TurnstileBuilder>((ref) => platformTurnstile);

/// Turnstile challenge for the school SSO sign-in form (SDD §7 #15). Fails closed: without a site key
/// no token is ever produced and the form stays disabled. Tokens are single-use — give the field a new
/// key after a failed submit to get a fresh challenge.
class TurnstileField extends ConsumerWidget {
  const TurnstileField({super.key, required this.onToken});

  final ValueChanged<String?> onToken;

  static final _siteKeyPattern = RegExp(r'^[A-Za-z0-9_-]{1,100}$');

  /// A site key the challenge can run with, on a client that can show it; otherwise the form fails closed.
  static bool usable(String siteKey) => _siteKeyPattern.hasMatch(siteKey) && platformTurnstileSupported;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final siteKey = ref.watch(appConfigProvider).turnstileSiteKey;
    if (!usable(siteKey)) {
      return Text(AppLocalizations.of(context).turnstileUnavailable, style: TextStyle(color: Theme.of(context).colorScheme.error));
    }
    return Center(child: ref.watch(turnstileBuilderProvider)(siteKey, onToken));
  }
}

/// UniBooks' design for a form behind the (usually invisible) challenge: the submit button works before
/// a token has come; a submit without one waits ([awaitingChallenge]) and goes out by itself as soon as
/// the token arrives. A check that fails while waiting ends the wait with `auth.errTurnstileFailed`.
mixin TurnstileGate<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String? _token;
  int _challenge = 0;
  bool _failed = false;
  VoidCallback? _resubmit;
  ValueChanged<Object>? _onFailed;

  /// A submit is waiting for the challenge's token.
  bool get awaitingChallenge => _resubmit != null;

  /// False without a usable site key: no token can ever come, so the form stays disabled (fails closed).
  bool get challengeAvailable => TurnstileField.usable(ref.watch(appConfigProvider).turnstileSiteKey);

  /// The challenge; a new key after [spendChallenge] gives a fresh one.
  Widget turnstileField() => TurnstileField(key: ValueKey('turnstile-$_challenge'), onToken: _onToken);

  /// The token to send now, or null: then [resubmit] runs when a token comes, or [onFailed] if the check fails.
  String? takeChallengeToken(VoidCallback resubmit, ValueChanged<Object> onFailed) {
    final token = _token;
    if (token != null) return token;
    setState(() {
      _resubmit = resubmit;
      _onFailed = onFailed;
      // The last check failed and will not try again by itself: start a fresh one.
      if (_failed) {
        _failed = false;
        _challenge++;
      }
    });
    return null;
  }

  /// Tokens are single-use: call after a sent token was refused (inside the page's setState).
  void spendChallenge() {
    _token = null;
    _challenge++;
  }

  void _onToken(String? token) {
    if (!mounted) return;
    final resubmit = _resubmit;
    final onFailed = _onFailed;
    setState(() {
      _token = token;
      _failed = token == null;
      _resubmit = null;
      _onFailed = null;
    });
    if (resubmit == null) return;
    if (token != null) {
      resubmit();
    } else {
      onFailed?.call(const AppError(code: 'auth.errTurnstileFailed'));
    }
  }
}
