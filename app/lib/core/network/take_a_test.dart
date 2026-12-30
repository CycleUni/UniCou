import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'take_a_test_stub.dart' if (dart.library.js_interop) 'take_a_test_web.dart' as page;

/// Windows Take a Test as this page sees it, through its `SecureBrowser` API (docs/05-seb-api.md §8). Only decides what the
/// App shows and reports: a page can fake the object, so the server never trusts it.
bool inTakeATest() => page.inTakeATest();

/// Whether Take a Test has locked the PC now. Null outside Take a Test, or when it gives no answer within 2 seconds.
Future<bool?> takeATestSecure() async => parseTakeATestSecure(await page.askEnvironmentSecure());

/// Asks Take a Test to lock the PC. Its answer is not to be trusted: ask [takeATestSecure] whether it did.
Future<void> requestTakeATestLockdown() => page.askLockDown();

/// The answer of `isEnvironmentSecure`: an object, mostly as a JSON string, whose `secure` is a bool or, as in Microsoft's
/// documentation, the text "true" or "false".
bool? parseTakeATestSecure(Object? answer) {
  Object? decoded = answer;
  if (answer is String) {
    try {
      decoded = jsonDecode(answer);
    } on FormatException {
      return null;
    }
  }
  if (decoded is! Map) return null;
  return switch (decoded['secure']) {
    final bool secure => secure,
    final String secure => secure.trim().toLowerCase() == 'true',
    _ => false,
  };
}

/// The functions above, replaced in tests and by the demo.
final inTakeATestProvider = Provider<bool>((_) => inTakeATest());
final takeATestSecureProvider = Provider<Future<bool?> Function()>((_) => takeATestSecure);
final requestTakeATestLockdownProvider = Provider<Future<void> Function()>((_) => requestTakeATestLockdown);
