import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Stable per-install id: `hello.device_id` (one socket per device, 4009) and check-in `device_id`.
/// Not a secret; loaded in main() and overridden there.
final deviceIdProvider = Provider<String>((ref) => const Uuid().v4());

Future<String> loadDeviceId() async {
  const key = 'uc_device_id';
  try {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(key);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = const Uuid().v4();
    await prefs.setString(key, id);
    return id;
  } on Object {
    return const Uuid().v4();
  }
}
