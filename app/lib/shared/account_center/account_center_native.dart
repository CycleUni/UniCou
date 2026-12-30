import 'account_center.dart';

/// The app signs in with Apple / Google natively; only the web leaves for the CycleUni page.
bool get accountCenterRedirectSupported => false;

Future<void> goToAccountCenter(String center, {String? method, required AccountCenterDemand demand}) async {}

void captureAccountCenterReturn() {}

AccountCenterReturn? takeAccountCenterReturn() => null;

AccountCenterPrompt? promptAccountCenter(String center) => null;

bool relayAccountCenterReturn() => false;

AccountCenterWindow? openAccountCenterWindow(String center, {String? method}) => null;
