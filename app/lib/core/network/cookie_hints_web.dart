import 'package:web/web.dart' as web;

/// Only the non-HttpOnly hints (`uc_session`, `uc_access`, `uc_signed_out`) are visible here — never the tokens.
String readCookieHints() => web.document.cookie;
