import 'package:flutter/foundation.dart';

import '../../core/l10n/date_text.dart';
import '../../core/time/region_terms.dart';
import '../../l10n/gen/app_localizations.dart';

/// How a course's dates are set (SDD §22.71): a term, two dates picked by hand, or no end.
enum CourseDateMode { term, range, open }

/// A server without `date_mode` only has terms.
CourseDateMode courseDateModeFromWire(Object? m) => switch (m) {
  'range' => CourseDateMode.range,
  'open' => CourseDateMode.open,
  _ => CourseDateMode.term,
};

/// A course's dates as people read and pick them: a term's name, or days in the course's region (only the year, month
/// and day of [start] and [end] count; [end] is the last day). Only the mode's own fields are kept.
@immutable
class CourseDates {
  const CourseDates.term(this.semester) : mode = CourseDateMode.term, start = null, end = null;
  const CourseDates.range(this.start, this.end) : mode = CourseDateMode.range, semester = null;
  const CourseDates.open(this.start) : mode = CourseDateMode.open, semester = null, end = null;

  /// From the course JSON's bounds; `ends_at` is the midnight after the last day.
  factory CourseDates.of({required CourseDateMode mode, String? semester, String? region, int? startsAt, int? endsAt}) {
    final start = startsAt == null ? null : regionDay(region, startsAt);
    if (mode == CourseDateMode.term) return CourseDates.term(semester);
    if (mode == CourseDateMode.open) return CourseDates.open(start);
    final after = endsAt == null ? null : regionDay(region, endsAt);
    return CourseDates.range(start, after == null ? null : DateTime.utc(after.year, after.month, after.day - 1));
  }

  final CourseDateMode mode;

  /// null = the region's current term.
  final String? semester;
  final DateTime? start;
  final DateTime? end;

  static String? _iso(DateTime? d) =>
      d == null ? null : '${'${d.year}'.padLeft(4, '0')}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  /// The request fields: the mode with all of its dates. A term goes without its mode, as older servers know it, unless
  /// [leavesDates]: the course had dates of its own until now.
  Map<String, Object?> toBody({bool leavesDates = false}) => switch (mode) {
    CourseDateMode.term => {if (leavesDates) 'date_mode': 'term', if (semester?.isNotEmpty ?? false) 'semester': semester},
    CourseDateMode.range => {'date_mode': 'range', 'start_date': _iso(start), 'end_date': _iso(end)},
    CourseDateMode.open => {'date_mode': 'open', 'start_date': _iso(start)},
  };

  /// What the course shows as its time: the term, "2026/9/1 – 2026/12/31", "No end date"; null = nothing known.
  String? text(AppLocalizations l10n) {
    final from = start == null ? null : dateText(l10n, start!);
    final to = end == null ? null : dateText(l10n, end!);
    return switch (mode) {
      CourseDateMode.term => (semester?.isEmpty ?? true) ? null : semester,
      CourseDateMode.range => from == null || to == null ? null : '$from – $to',
      CourseDateMode.open => from == null ? l10n.courseDateModeOpen : l10n.courseDatesFrom(from),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is CourseDates &&
      other.mode == mode &&
      other.semester == semester &&
      _iso(other.start) == _iso(start) &&
      _iso(other.end) == _iso(end);

  @override
  int get hashCode => Object.hash(mode, semester, _iso(start), _iso(end));
}
