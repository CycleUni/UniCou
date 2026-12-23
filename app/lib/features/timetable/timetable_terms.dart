import '../../core/time/region_terms.dart';
import '../../l10n/gen/app_localizations.dart';
import '../courses/course_models.dart';

enum TimetableTermKind { past, current, next }

/// One choice of the timetable's term switcher.
class TimetableTerm {
  const TimetableTerm(this.kind, {required this.startsAt, required this.endsAt, required this.name});

  final TimetableTermKind kind;
  final int startsAt;
  final int endsAt;

  /// The term's code, or the days of a past course that lies in no listed term. A term without a name is the current
  /// one when nothing tells what it is called.
  final CourseDates name;

  bool get isCurrent => kind == TimetableTermKind.current;

  /// The same term keeps its key when it turns from next into current.
  String get key => '$startsAt-$endsAt';

  String label(AppLocalizations l10n) {
    final text = name.text(l10n);
    return switch (kind) {
      TimetableTermKind.current => text == null ? l10n.timetableThisTerm : l10n.courseTermCurrent(text),
      TimetableTermKind.next => l10n.courseTermNext(text ?? ''),
      TimetableTermKind.past => text ?? '',
    };
  }

  /// Whether [c] is on this term's week (SDD §22.75).
  /// - Current: every course running now (as reminders and Home have it), and hand-dated or open ones that begin before
  ///   the term is over. One that has ended is left out.
  /// - Next, past: a course of a term when the middle of its own term lies in this one, so with calendars of several
  ///   regions it is in exactly one; a hand-dated one when they overlap at all.
  /// - An open course is never in the past ones, and a course whose term is unknown only in the current one.
  bool shows(CourseSummary c, int nowMs) {
    final start = c.startsAt;
    final end = c.endsAt;
    if (isCurrent) {
      if (c.isArchived) return false;
      if (c.onTimetable(nowMs)) return true;
      return c.dateMode != CourseDateMode.term && (end == null || nowMs < end) && start! < endsAt;
    }
    if (c.dateMode == CourseDateMode.open) return kind == TimetableTermKind.next && (start == null || start < endsAt);
    if (start == null || end == null) return false;
    if (c.dateMode == CourseDateMode.range) return start < endsAt && startsAt < end;
    final middle = start + (end - start) ~/ 2;
    return startsAt <= middle && middle < endsAt;
  }
}

/// [active] and [archived] as one list. The nightly run may have moved a course from one to the other between the two
/// answers: it counts once, as archived.
List<CourseSummary> mergeArchived(List<CourseSummary> active, List<CourseSummary> archived) {
  final moved = {for (final c in archived) c.id};
  return [...active.where((c) => !moved.contains(c.id)), ...archived];
}

/// The terms the timetable offers, worked out from what is already on the device: the courses' own dates and the
/// calendars of `GET /config`. Costs no request.
class TimetableTerms {
  const TimetableTerms._({
    required this.current,
    required this.next,
    required this.nextIsNear,
    required this.nextHasCourse,
    required this.past,
  });

  /// How long before it begins the next term is offered to everyone (SDD §22.75).
  static const nearMs = 45 * Duration.millisecondsPerDay;

  /// [archived]: the archived courses once they were asked for; without them [past] only has terms of courses the
  /// nightly run has not archived yet.
  factory TimetableTerms.of(
    List<CourseSummary> courses, {
    required int nowMs,
    List<RegionTerms> calendars = const [],
    List<CourseSummary> archived = const [],
  }) {
    final region = _regionOf(courses, nowMs);
    // The region's terms: the calendar's, then those its courses are in (an older server sends no calendar, and a
    // session kept open for months outlives the one it has).
    final known = <Term>[
      for (final r in calendars)
        if (r.id == region) ...[r.current, r.next],
      for (final c in courses)
        if (c.region == region) ?_termOf(c),
    ];
    final running = known.where((t) => t.startsAt <= nowMs && nowMs < t.endsAt).firstOrNull;
    final coming = known.where((t) => t.startsAt > nowMs).toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    final after = running == null ? coming.firstOrNull : coming.where((t) => t.startsAt == running.endsAt).firstOrNull;
    final current = TimetableTerm(
      TimetableTermKind.current,
      startsAt: running?.startsAt ?? nowMs,
      endsAt: running?.endsAt ?? after?.startsAt ?? nowMs + 1,
      name: CourseDates.term(running?.code),
    );
    final next = after == null
        ? null
        : TimetableTerm(TimetableTermKind.next, startsAt: after.startsAt, endsAt: after.endsAt, name: CourseDates.term(after.code));
    return TimetableTerms._(
      current: current,
      next: next,
      nextIsNear: next != null && next.startsAt - nowMs <= nearMs,
      // An open course is in every next term: it says nothing about this one.
      nextHasCourse: next != null && courses.any((c) => c.dateMode != CourseDateMode.open && next.shows(c, nowMs)),
      past: _past([...courses, ...archived], region, nowMs),
    );
  }

  final TimetableTerm current;
  final TimetableTerm? next;
  final bool nextIsNear;

  /// A course of the next term, or one with dates in it.
  final bool nextHasCourse;

  /// Newest first; only terms with class times to show.
  final List<TimetableTerm> past;

  bool get offersNext => next != null && (nextIsNear || nextHasCourse);

  static Term? _termOf(CourseSummary c) {
    final (code, start, end) = (c.semester, c.startsAt, c.endsAt);
    if (c.dateMode != CourseDateMode.term || code == null || code.isEmpty || start == null || end == null) return null;
    return Term(code: code, startsAt: start, endsAt: end);
  }

  /// Whose calendar the terms are: the one most of the running term courses are in, else most of all of them, else
  /// most of the courses of any kind, else Taiwan's (the server's default too). Equal counts go by id, so the answer does not depend on the list's order.
  static String _regionOf(List<CourseSummary> courses, int nowMs) {
    final passes = <bool Function(CourseSummary)>[
      (c) => _termOf(c) != null && c.onTimetable(nowMs),
      (c) => _termOf(c) != null,
      (_) => true,
    ];
    for (final counts in passes) {
      final count = <String, int>{};
      for (final c in courses) {
        final id = c.region;
        if (id == null || !counts(c)) continue;
        count[id] = (count[id] ?? 0) + 1;
      }
      if (count.isEmpty) continue;
      final ids = count.keys.toList()..sort((a, b) => count[a] == count[b] ? a.compareTo(b) : count[b]!.compareTo(count[a]!));
      return ids.first;
    }
    return 'tw';
  }

  /// The ended terms of [courses]: the region's own first, then whatever they do not cover (another region's term, hand
  /// picked dates) as entries of its own, so every past course with class times can be reached.
  static List<TimetableTerm> _past(List<CourseSummary> courses, String region, int nowMs) {
    int rank(CourseSummary c) => c.dateMode == CourseDateMode.range ? 2 : (c.region == region ? 0 : 1);
    final ended = [
      for (final c in courses)
        if (c.dateMode != CourseDateMode.open && c.meetings.isNotEmpty && c.startsAt != null && c.endsAt != null && c.endsAt! <= nowMs) c,
    ];
    final out = <TimetableTerm>[];
    for (final r in [0, 1, 2]) {
      for (final c in ended.where((c) => rank(c) == r)) {
        final t = TimetableTerm(TimetableTermKind.past, startsAt: c.startsAt!, endsAt: c.endsAt!, name: c.dates);
        final i = out.indexWhere((p) => p.shows(c, nowMs));
        if (i < 0) {
          out.add(t);
        } else if (out[i].key == t.key && _bareCode.hasMatch(out[i].name.semester ?? '')) {
          // The same term, as a school's roster ("1151") and as a teacher's course ("115-1") write it.
          out[i] = t;
        }
      }
    }
    return out..sort((a, b) => b.startsAt.compareTo(a.startsAt));
  }

  static final _bareCode = RegExp(r'^\d*$');
}
