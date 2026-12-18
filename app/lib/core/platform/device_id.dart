import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../storage/local_store.dart';

/// Stable per-install id: `hello.device_id` (one socket per device, 4009) and check-in `device_id`.
/// Not a secret; loaded in main() and overridden there.
final deviceIdProvider = Provider<String>((ref) => const Uuid().v4());

Future<String> loadDeviceId() async {
  const key = StoreKey.global('device_id', legacy: ['uc_device_id']);
  const store = LocalStore();
  final existing = await store.getString(key);
  if (existing != null && existing.isNotEmpty) return existing;
  final id = const Uuid().v4();
  await store.setString(key, id);
  return id;
}
