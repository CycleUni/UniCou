import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// D54: the appearance choice kept on this device only (never sent to the server): follow the
/// system, or pin light / dark. Mirrors the language preference (core/l10n/locale.dart).
enum AppearancePref {
  system,
  light,
  dark;

  ThemeMode get themeMode => switch (this) {
    AppearancePref.system => ThemeMode.system,
    AppearancePref.light => ThemeMode.light,
    AppearancePref.dark => ThemeMode.dark,
  };
}

/// Where the preference is kept (shared_preferences: localStorage on web). Overridable in tests.
abstract class AppearanceStore {
  Future<AppearancePref> load();
  Future<void> save(AppearancePref pref);
}

class SharedPrefsAppearanceStore implements AppearanceStore {
  static const key = 'uc_appearance';

  @override
  Future<AppearancePref> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(key);
      return AppearancePref.values.firstWhere((p) => p.name == v, orElse: () => AppearancePref.system);
    } on Object {
      return AppearancePref.system;
    }
  }

  @override
  Future<void> save(AppearancePref pref) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, pref.name);
    } on Object {
      // Not persisted (private mode, blocked storage): the choice still applies for this run.
    }
  }
}

class MemoryAppearanceStore implements AppearanceStore {
  AppearancePref value = AppearancePref.system;
  @override
  Future<AppearancePref> load() async => value;
  @override
  Future<void> save(AppearancePref pref) async => value = pref;
}

final appearanceStoreProvider = Provider<AppearanceStore>((ref) => SharedPrefsAppearanceStore());

/// Initial value is loaded in main() (overridden there) so the first frame is already in the
/// chosen appearance, with no light/dark flash.
final initialAppearanceProvider = Provider<AppearancePref>((ref) => AppearancePref.system);

final appearanceProvider = NotifierProvider<AppearanceController, AppearancePref>(AppearanceController.new);

class AppearanceController extends Notifier<AppearancePref> {
  @override
  AppearancePref build() => ref.read(initialAppearanceProvider);

  Future<void> set(AppearancePref pref) async {
    state = pref;
    await ref.read(appearanceStoreProvider).save(pref);
  }
}
