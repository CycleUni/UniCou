import '../../l10n/gen/app_localizations.dart';

/// `HH:MM` → minutes since midnight.
int minuteOfDay(String hhmm) {
  final parts = hhmm.split(':');
  if (parts.length != 2) return 0;
  return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
}

/// Minutes since midnight → `HH:MM`.
String hhmmOf(int minute) => '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

/// One class period (SDD §22.10): a free-text label and its Asia/Taipei wall-clock range.
class ClassPeriod {
  const ClassPeriod({required this.label, required this.startTime, required this.endTime});

  factory ClassPeriod.fromJson(Map<String, dynamic> j) =>
      ClassPeriod(label: j['label'] as String? ?? '', startTime: j['start_time'] as String? ?? '', endTime: j['end_time'] as String? ?? '');

  final String label;

  /// `HH:MM`.
  final String startTime;
  final String endTime;

  int get startMinute => minuteOfDay(startTime);
  int get endMinute => minuteOfDay(endTime);

  Map<String, dynamic> toJson() => {'label': label.trim(), 'start_time': startTime, 'end_time': endTime};

  @override
  bool operator ==(Object other) =>
      other is ClassPeriod && other.label == label && other.startTime == startTime && other.endTime == endTime;

  @override
  int get hashCode => Object.hash(label, startTime, endTime);
}

/// Where an effective table comes from: the course's or the user's own, the school default, or the built-in one.
enum PeriodSource { course, user, school, builtin }

PeriodSource periodSourceFromWire(String? s) => switch (s) {
  'course' => PeriodSource.course,
  'user' => PeriodSource.user,
  'school' => PeriodSource.school,
  _ => PeriodSource.builtin,
};

/// Built-in table of the backend (POLICY BUILTIN_PERIODS): used when a response has no table.
const builtinPeriods = [
  ClassPeriod(label: '1', startTime: '08:10', endTime: '09:00'),
  ClassPeriod(label: '2', startTime: '09:10', endTime: '10:00'),
  ClassPeriod(label: '3', startTime: '10:20', endTime: '11:10'),
  ClassPeriod(label: '4', startTime: '11:20', endTime: '12:10'),
  ClassPeriod(label: '5', startTime: '12:20', endTime: '13:10'),
  ClassPeriod(label: '6', startTime: '13:20', endTime: '14:10'),
  ClassPeriod(label: '7', startTime: '14:20', endTime: '15:10'),
  ClassPeriod(label: '8', startTime: '15:30', endTime: '16:20'),
  ClassPeriod(label: '9', startTime: '16:30', endTime: '17:20'),
  ClassPeriod(label: '10', startTime: '17:30', endTime: '18:20'),
  ClassPeriod(label: '11', startTime: '18:25', endTime: '19:15'),
  ClassPeriod(label: '12', startTime: '19:20', endTime: '20:10'),
  ClassPeriod(label: '13', startTime: '20:15', endTime: '21:05'),
  ClassPeriod(label: '14', startTime: '21:10', endTime: '22:00'),
];

/// An effective period table `{periods, source}` (GET /periods, /me `periods`, course `periods`).
class PeriodTable {
  const PeriodTable({required this.periods, required this.source});

  /// `json` may be null or malformed (an older server): the built-in table.
  factory PeriodTable.fromJson(Object? json) {
    if (json is! Map) return builtin;
    final raw = json['periods'];
    final periods = [
      if (raw is List)
        for (final p in raw)
          if (p is Map) ClassPeriod.fromJson(Map<String, dynamic>.from(p)),
    ];
    if (periods.isEmpty) return builtin;
    return PeriodTable(periods: periods, source: periodSourceFromWire(json['source'] as String?));
  }

  static const builtin = PeriodTable(periods: builtinPeriods, source: PeriodSource.builtin);

  final List<ClassPeriod> periods;
  final PeriodSource source;

  int get length => periods.length;

  /// Index of the period whose time contains [minute] (start inclusive, end exclusive), or -1.
  int indexAt(int minute) => periods.indexWhere((p) => p.startMinute <= minute && minute < p.endMinute);

  /// Same periods (labels and times), whatever the source.
  bool sameTimes(PeriodTable other) {
    if (other.length != length) return false;
    for (var i = 0; i < length; i++) {
      if (other.periods[i] != periods[i]) return false;
    }
    return true;
  }
}

/// Short labels (numbers, letters such as A–D) read as "Period N"; anything longer is shown as written.
bool _isShortLabel(String label) => RegExp(r'^[0-9A-Za-z]{1,2}$').hasMatch(label);

/// "Period 3" or a custom label as written.
String periodName(AppLocalizations l, String label) => _isShortLabel(label) ? l.periodNth(label) : label;

/// "Periods 3–4", "Period 3" (one period) or "Lunch–A" for custom labels.
String periodRangeName(AppLocalizations l, String from, String to) {
  if (from == to) return periodName(l, from);
  if (_isShortLabel(from) && _isShortLabel(to)) return l.periodRangeNth(from, to);
  return '$from–$to';
}

/// Label of a source as people read it.
String periodSourceLabel(AppLocalizations l, PeriodSource s) => switch (s) {
  PeriodSource.course => l.periodSourceCourse,
  PeriodSource.user => l.periodSourceUser,
  PeriodSource.school => l.periodSourceSchool,
  PeriodSource.builtin => l.periodSourceBuiltin,
};

/// The checks the backend schema makes on a table (`periods.validation.*`), with the same field names,
/// so client and server problems show in the same place. Times come from a picker, so their format is fine.
Map<String, String> validatePeriods(List<ClassPeriod> periods, {required int max, required int labelMax}) {
  final f = <String, String>{};
  if (periods.isEmpty) f['periods'] = 'periods.validation.required';
  if (periods.length > max) f['periods'] = 'periods.validation.tooMany';
  final seen = <String>{};
  for (var i = 0; i < periods.length; i++) {
    final p = periods[i];
    final label = p.label.trim();
    if (label.isEmpty) {
      f['periods.$i.label'] = 'periods.validation.labelRequired';
    } else if (label.length > labelMax) {
      f['periods.$i.label'] = 'periods.validation.labelTooLong';
    } else if (!seen.add(label)) {
      f['periods.$i.label'] = 'periods.validation.labelDuplicate';
    }
    if (p.endMinute <= p.startMinute) f['periods.$i.end_time'] = 'periods.validation.endBeforeStart';
    if (i > 0 && p.startMinute < periods[i - 1].endMinute) f['periods.$i'] = 'periods.validation.overlap';
  }
  return f;
}
