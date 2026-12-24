import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../storage/local_store.dart';

/// Stable per-install id: check-in `device_id` and the exam monitor's.
/// Not a secret; loaded in main() and overridden there.
final deviceIdProvider = Provider<String>((ref) => const Uuid().v4());

/// This running copy of the App (one browser tab, one process): the live socket's `hello.device_id`. The server closes an
/// older socket with the same id (4009), which must only ever be this copy's own: two tabs of one browser are both in use
/// (the console and the projector, the same exam twice).
final liveClientIdProvider = Provider<String>((ref) => const Uuid().v4());

Future<String> loadDeviceId() async {
  const key = StoreKey.global('device_id', legacy: ['uc_device_id']);
  const store = LocalStore();
  final existing = await store.getString(key);
  if (existing != null && existing.isNotEmpty) return existing;
  final id = const Uuid().v4();
  await store.setString(key, id);
  return id;
}
