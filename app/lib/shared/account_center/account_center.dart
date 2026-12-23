import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'account_center_native.dart'
    if (dart.library.js_interop) 'account_center_web.dart'
    show accountCenterRedirectSupported, openAccountCenterWindow, promptAccountCenter;

export 'account_center_native.dart'
    if (dart.library.js_interop) 'account_center_web.dart'
    show captureAccountCenterReturn, goToAccountCenter, relayAccountCenterReturn, takeAccountCenterReturn;

/// What the account centre sent the browser back with.
class AccountCenterReturn {
  const AccountCenterReturn({required this.code, required this.verifier, required this.redirectUri});

  final String code;
  final String verifier;
  final String redirectUri;
}

/// Kept so the web and native files share one signature for [goToAccountCenter]'s caller.
typedef AccountCenterRef = WidgetRef;

/// The browser's own account chooser over this page, showing who is signed in at CycleUni (FedCM). [result] is null when
/// there is nobody to show, the person closed it, or anything failed: the sign-in buttons under it always work.
class AccountCenterPrompt {
  const AccountCenterPrompt({required this.result, required this.cancel});

  final Future<AccountCenterReturn?> result;

  /// Close it (another way in was chosen, or the page is gone).
  final void Function() cancel;
}

/// Opens the chooser for the account centre at the given address; null where the browser has none. A provider so that
/// tests can stand in for the browser.
final accountCenterPromptProvider = Provider<AccountCenterPrompt? Function(String center)>((ref) => promptAccountCenter);

/// Whether signing in happens on CycleUni's own page (the web), given a deployment with shared accounts. A provider so that
/// tests can stand in for the browser.
final accountCenterRedirectProvider = Provider<bool>((ref) => accountCenterRedirectSupported);

/// CycleUni's sign-in page in a window of its own, for "confirm your identity": this page stays as it is.
class AccountCenterWindow {
  const AccountCenterWindow({required this.result, required this.cancel});

  /// Null when it was cancelled there. Never completes when the person just closes the window: that cannot be told
  /// (Cross-Origin-Opener-Policy), so nothing may wait for this alone.
  final Future<AccountCenterReturn?> result;

  /// Stop listening (another way was chosen, or the dialog is gone).
  final void Function() cancel;
}

/// Opens that window; null when the browser blocked it. Call it directly in the tap: later, browsers block it.
final accountCenterWindowProvider = Provider<AccountCenterWindow? Function(String center, {String? method})>(
  (ref) => openAccountCenterWindow,
);
