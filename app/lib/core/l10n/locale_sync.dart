import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_state.dart';
import '../auth/session.dart';
import 'locale.dart';

/// Account language on the wire (`PATCH /me` `locale`).
String localeWire(Locale l) => l.languageCode == 'en' ? 'en' : 'zh-TW';

LanguagePref languageFromWire(String? w) => w == 'en' ? LanguagePref.en : LanguagePref.zhTw;

/// Device languages, read again when the system setting changes while the App runs; overridable in tests.
final deviceLocalesProvider = Provider<List<Locale>>((ref) {
  final observer = _LocalesObserver(ref.invalidateSelf);
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(observer));
  return WidgetsBinding.instance.platformDispatcher.locales;
});

class _LocalesObserver with WidgetsBindingObserver {
  _LocalesObserver(this.onChange);
  final void Function() onChange;

  @override
  void didChangeLocales(List<Locale>? locales) => onChange();
}

/// C-AUTH-05: keeps the account's `locale` (used for mails) and the UI language in step.
///  - after sign-in: a device following the system language takes the account's language; a language
///    chosen on this device (e.g. on the sign-in screen) is kept and saved to the account;
///  - while signed in: every language change is saved with `PATCH /me`.
/// The phone App ([systemLanguageOnly]) never takes the account's language, which would pin the App to it and leave
/// the system setting without effect: the system's language is saved to the account after sign-in and when it changes.
/// Failures are silent — the UI language still applies locally.
final localeSyncProvider = Provider<void>((ref) {
  String effectiveWire(LanguagePref p) => localeWire(p.locale ?? resolveLocale(ref.read(deviceLocalesProvider)));

  Future<void> push(String wire) async {
    final me = ref.read(authStateProvider);
    // An exam-only session (Safe Exam Browser sign-in) cannot change the account.
    if (me is! SignedIn || me.examSession != null || me.locale == wire) return;
    try {
      await ref.read(sessionProvider).updateMe(locale: wire);
    } on Object {
      // Not saved on the server; retried on the next change or sign-in.
    }
  }

  ref.listen<AuthState>(authStateProvider, (prev, next) {
    if (next is! SignedIn || (prev is SignedIn && prev.userId == next.userId)) return;
    final pref = ref.read(languageProvider);
    final server = next.locale;
    if (systemLanguageOnly) {
      push(effectiveWire(pref));
    } else if (pref == LanguagePref.system) {
      if (server != null && server != effectiveWire(pref)) ref.read(languageProvider.notifier).set(languageFromWire(server));
    } else {
      push(effectiveWire(pref));
    }
  });

  ref.listen<LanguagePref>(languageProvider, (prev, next) {
    if (prev != next) push(effectiveWire(next));
  });

  ref.listen<List<Locale>>(deviceLocalesProvider, (_, _) {
    if (systemLanguageOnly) push(effectiveWire(ref.read(languageProvider)));
  });
});
