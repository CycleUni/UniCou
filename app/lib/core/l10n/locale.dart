import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browser_ui_language_stub.dart' if (dart.library.js_interop) 'browser_ui_language_web.dart';

/// UI languages: Traditional Chinese (default) and English.
const supportedLocales = [Locale('zh', 'TW'), Locale('en')];

/// The user's choice: follow the device, or a fixed language.
enum LanguagePref {
  system,
  zhTw,
  en;

  Locale? get locale => switch (this) {
    LanguagePref.system => null,
    LanguagePref.zhTw => const Locale('zh', 'TW'),
    LanguagePref.en => const Locale('en'),
  };
}

/// Device locales → supported locale: the first Chinese or English entry wins; anything else gets zh_TW. A browser's
/// list goes by [resolveBrowserLocale].
Locale resolveLocale(List<Locale>? device) {
  if (kIsWeb) return resolveBrowserLocale(device, ui: browserUiLanguage());
  for (final l in device ?? const <Locale>[]) {
    if (l.languageCode == 'zh') return supportedLocales.first;
    if (l.languageCode == 'en') return const Locale('en');
  }
  return supportedLocales.first;
}

/// The web: Chinese when the browser's list or its own menus ([ui], a language tag) name Chinese anywhere, since Chrome on
/// a Chinese computer or phone often puts English first or lists only English; otherwise English when listed, else zh_TW.
Locale resolveBrowserLocale(List<Locale>? listed, {required String? ui}) {
  final codes = {for (final l in listed ?? const <Locale>[]) l.languageCode, ?ui?.toLowerCase().split('-').first};
  return !codes.contains('zh') && codes.contains('en') ? const Locale('en') : supportedLocales.first;
}

/// The phone App (Android / iOS) has no language choice of its own: the language is the one picked in the system
/// settings (Android 13+ Settings › Apps › UniCou › Language; iOS Settings › UniCou › Language), and a choice kept
/// by an earlier version is ignored. Set in main(); the web keeps its in-App choice.
bool systemLanguageOnly = false;

/// Where the preference is kept (shared_preferences: localStorage on web). Overridable in tests.
abstract class LanguageStore {
  Future<LanguagePref> load();
  Future<void> save(LanguagePref pref);
}

class SharedPrefsLanguageStore implements LanguageStore {
  static const key = 'uc_language';

  @override
  Future<LanguagePref> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(key);
      return LanguagePref.values.firstWhere((p) => p.name == v, orElse: () => LanguagePref.system);
    } on Object {
      return LanguagePref.system;
    }
  }

  @override
  Future<void> save(LanguagePref pref) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, pref.name);
    } on Object {
      // Not persisted (private mode, blocked storage): the choice still applies for this run.
    }
  }
}

class MemoryLanguageStore implements LanguageStore {
  LanguagePref value = LanguagePref.system;
  @override
  Future<LanguagePref> load() async => value;
  @override
  Future<void> save(LanguagePref pref) async => value = pref;
}

final languageStoreProvider = Provider<LanguageStore>((ref) => SharedPrefsLanguageStore());

/// Initial value is loaded in main() (overridden there) so the first frame is already in the right language.
final initialLanguageProvider = Provider<LanguagePref>((ref) => LanguagePref.system);

final languageProvider = NotifierProvider<LanguageController, LanguagePref>(LanguageController.new);

class LanguageController extends Notifier<LanguagePref> {
  @override
  LanguagePref build() => systemLanguageOnly ? LanguagePref.system : ref.read(initialLanguageProvider);

  Future<void> set(LanguagePref pref) async {
    state = pref;
    await ref.read(languageStoreProvider).save(pref);
  }
}
