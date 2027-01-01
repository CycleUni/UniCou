import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/storage/page_cache.dart';
import '../../core/time/clock.dart';
import '../../shared/widgets/saved_copy.dart';
import '../courses/shown_courses.dart';
import '../timetable/personal_timetable.dart' show PersonalEntry, ownTimetableFromJson;
import 'home_models.dart';
import 'home_repository.dart';
import 'home_today.dart';

/// Home for the page to draw: [homeProvider]'s, else the copy, which tells nothing of what is open now. Its classes are for the
/// page to add ([homeOfCopy]).
final shownHomeProvider = Provider.autoDispose<Shown<HomeSummary>>((ref) {
  final server = ref.watch(homeProvider);
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final copy = userId == null ? null : ref.watch(pageCacheProvider).read(userId, CacheEntry.home);
  return shownOf(
    server,
    copy,
    // The clock of the server is not known now: this device's counts, so the offset is 0.
    (json) => HomeSummary.fromJson({
      ...json,
      'live': const <Object>[],
      'today': const <Object>[],
    }, receivedAt: (json['server_now'] as num?)?.toInt() ?? 0).copyWith(todayKnown: false),
  );
});

/// The copy [s], written at [savedAt], with today's classes: worked out from the saved timetable for the day it is as the page is
/// built, never taken from the day it was written. Asks the server for nothing: the course list and the hand-added classes are
/// looked up where they were kept. The time returned is that of the oldest copy the page then draws from.
(HomeSummary, DateTime) homeOfCopy(WidgetRef ref, HomeSummary s, DateTime savedAt) {
  final nowMs = ref.watch(clockProvider)().millisecondsSinceEpoch;
  final known = ref.watch(shownKnownCoursesProvider);
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final copy = userId == null ? null : ref.watch(pageCacheProvider).read(userId, CacheEntry.timetable);
  List<PersonalEntry>? personal;
  try {
    if (copy != null) personal = ownTimetableFromJson(copy.data).entries;
  } on Object {
    // Not one this version can read: the hand-added classes are not known.
  }
  final today = todayOnOwnClock(known?.courses ?? const [], personal, nowMs);
  final whole = known != null && personal != null;
  // "No classes today" is drawn from both.
  final none = today.isEmpty && whole;
  final times = [
    savedAt,
    if (none || today.any((t) => !t.personal)) ?known?.savedAt,
    if (none || today.any((t) => t.personal)) ?copy?.savedAt,
  ];
  return (s.copyWith(today: today, todayKnown: whole), times.reduce((a, b) => b.isBefore(a) ? b : a));
}
