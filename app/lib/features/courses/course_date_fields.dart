import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/time/clock.dart';
import '../../core/time/region_terms.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'course_dates.dart';
import 'course_terms.dart';

/// What a create, edit or copy form holds of a course's dates. Fields of the modes not chosen are kept while the form
/// is open, so switching back and forth loses nothing.
class CourseDatesDraft {
  CourseDatesDraft([CourseDates? own])
    : mode = own?.mode ?? CourseDateMode.term,
      semester = own?.semester,
      start = own?.start,
      end = own?.end;

  CourseDateMode mode;

  /// null = the default: the teacher's calendar (or the course's own) and its current term.
  String? region;
  String? semester;
  DateTime? start;
  DateTime? end;

  CourseDates get dates => switch (mode) {
    CourseDateMode.term => CourseDates.term(semester),
    CourseDateMode.range => CourseDates.range(start, end),
    CourseDateMode.open => CourseDates.open(start),
  };

  String? startError(AppLocalizations l10n) =>
      mode == CourseDateMode.range && start == null ? l10n.v_courses_validation_dateRequired : null;

  String? endError(AppLocalizations l10n) {
    if (mode != CourseDateMode.range) return null;
    if (end == null) return l10n.v_courses_validation_dateRequired;
    return start != null && _day(end!).isBefore(_day(start!)) ? l10n.v_courses_validation_dateOrder : null;
  }

  bool get valid => mode != CourseDateMode.range || (start != null && end != null && !_day(end!).isBefore(_day(start!)));
}

DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// A course's dates (SDD §22.75): term, custom dates or no end, then that choice's own fields. [managed] (made by the
/// school's roster sync) stays with terms. [error] is the server's answer; [validate] shows a local error once the form
/// was submitted.
class CourseDateFields extends ConsumerWidget {
  const CourseDateFields({
    super.key,
    required this.draft,
    required this.onChanged,
    this.ownRegion,
    this.ownSemester,
    this.showRegion = true,
    this.managed = false,
    this.enabled = true,
    this.error,
    this.validate,
  });

  final CourseDatesDraft draft;

  /// [draft] was changed: rebuild the form.
  final VoidCallback onChanged;
  final String? ownRegion;
  final String? ownSemester;
  final bool showRegion;
  final bool managed;
  final bool enabled;
  final Object? error;
  final String? Function(String? error)? validate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(appConfigProvider);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, error, f);
    void set(VoidCallback change) {
      change();
      onChanged();
    }

    final mode = draft.mode;
    final dated = mode != CourseDateMode.term;
    final region = draft.region ?? ownRegion ?? ref.watch(termChoicesProvider).value?.region;
    final today = regionToday(region, ref.watch(clockProvider)().millisecondsSinceEpoch);
    final max = Duration(days: config.courseRangeMaxDays);
    final start = draft.start;
    final earliestEnd = start != null && _day(start).isAfter(today) ? start : today;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // An older server (no COURSE_IDLE_DAYS) only knows terms.
        if (config.courseIdleDays > 0)
          USelect<CourseDateMode>(
            key: const ValueKey('course-date-mode'),
            label: l10n.courseDateMode,
            options: [
              USelectOption(CourseDateMode.term, l10n.courseDateModeTerm),
              USelectOption(CourseDateMode.range, l10n.courseDateModeRange),
              USelectOption(CourseDateMode.open, l10n.courseDateModeOpen),
            ],
            value: mode,
            onChanged: !enabled || managed ? null : (m) => set(() => draft.mode = m),
            error: err('date_mode'),
            helper: managed
                ? l10n.v_courses_validation_dateModeManaged
                : mode == CourseDateMode.open
                ? (config.courseIdleDays == 365 ? l10n.courseOpenHintYear : l10n.courseOpenHint(config.courseIdleDays))
                : null,
          ),
        CourseTermFields(
          region: draft.region,
          semester: draft.semester,
          ownRegion: ownRegion,
          own: ownSemester,
          showRegion: showRegion,
          showTerm: !dated,
          onChanged: !enabled
              ? null
              : (r, t) => set(() {
                  draft.region = r;
                  draft.semester = t;
                }),
          regionError: err('region'),
          error: err('semester'),
        ),
        if (dated)
          UDateField(
            key: const ValueKey('course-start-date'),
            label: mode == CourseDateMode.open ? l10n.courseStartDateOptional : l10n.courseStartDate,
            required: mode == CourseDateMode.range,
            value: start,
            valueText: start == null ? null : dateText(l10n, start),
            firstDate: today.subtract(max - const Duration(days: 1)),
            lastDate: today.add(max),
            initialDate: today,
            onChanged: enabled ? (d) => set(() => draft.start = d) : null,
            onClear: mode == CourseDateMode.open ? () => set(() => draft.start = null) : null,
            error: validate?.call(draft.startError(l10n)) ?? err('start_date'),
          ),
        if (mode == CourseDateMode.range)
          UDateField(
            key: const ValueKey('course-end-date'),
            label: l10n.courseEndDate,
            required: true,
            value: draft.end,
            valueText: draft.end == null ? null : dateText(l10n, draft.end!),
            firstDate: earliestEnd,
            // It ends at the midnight after this day.
            lastDate: today.add(max - const Duration(days: 1)),
            initialDate: earliestEnd,
            onChanged: enabled ? (d) => set(() => draft.end = d) : null,
            helper: l10n.courseEndDateHint,
            error: validate?.call(draft.endError(l10n)) ?? err('end_date'),
          ),
      ],
    );
  }
}
