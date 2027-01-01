import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/storage/page_cache.dart';
import '../../shared/widgets/saved_copy.dart';
import 'personal_timetable.dart';

/// The hand-added classes as the timetable draws them: [personalTimetableProvider]'s, else the copy.
final shownTimetableProvider = Provider.autoDispose<Shown<OwnTimetable>>((ref) {
  final server = ref.watch(personalTimetableProvider);
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final copy = userId == null ? null : ref.watch(pageCacheProvider).read(userId, CacheEntry.timetable);
  return shownOf(server, copy, ownTimetableFromJson);
});
