import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'account_center_native.dart'
    if (dart.library.js_interop) 'account_center_web.dart'
    show accountCenterRedirectSupported, captureAccountCenterReturn, goToAccountCenter, takeAccountCenterReturn;

/// What the account centre sent the browser back with.
class AccountCenterReturn {
  const AccountCenterReturn({required this.code, required this.verifier, required this.redirectUri});

  final String code;
  final String verifier;
  final String redirectUri;
}

/// Kept so the web and native files share one signature for [goToAccountCenter]'s caller.
typedef AccountCenterRef = WidgetRef;
