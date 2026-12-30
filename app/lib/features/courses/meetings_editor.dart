import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/app_bar_action.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../periods/period_models.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Location limit of the backend schema (`courses.validation.meetingLocationTooLong`).
const meetingLocationMax = 50;

/// The checks `PUT /courses/{cid}/meetings` makes, with the same field names and keys, so client and
/// server problems show in the same place: periods inside the course's table of [periodCount] periods,
/// first ≤ last, no shared period on a day (1–2 then 3–4 is fine), at most [max] meetings.
Map<String, String> validateMeetings(List<CourseMeeting> meetings, int max, int periodCount) {
  final f = <String, String>{};
  if (meetings.length > max) f['meetings'] = 'courses.validation.meetingsTooMany';
  for (var i = 0; i < meetings.length; i++) {
    final m = meetings[i];
    if (m.periodFrom >= periodCount) {
      f['meetings.$i.period_from'] = 'courses.validation.meetingPeriodRange';
    } else if (m.periodTo >= periodCount) {
      f['meetings.$i.period_to'] = 'courses.validation.meetingPeriodRange';
    } else if (m.periodTo < m.periodFrom) {
      f['meetings.$i.period_to'] = 'courses.validation.meetingPeriodOrder';
    }
    if ((m.location ?? '').trim().length > meetingLocationMax) f['meetings.$i.location'] = 'courses.validation.meetingLocationTooLong';
  }
  for (var i = 0; i < meetings.length; i++) {
    for (var j = 0; j < i; j++) {
      final a = meetings[i];
      final b = meetings[j];
      if (a.weekday == b.weekday && a.periodFrom <= b.periodTo && b.periodFrom <= a.periodTo) {
        f.putIfAbsent('meetings.$i', () => 'courses.validation.meetingsOverlap');
        break;
      }
    }
  }
  return f;
}

/// "Periods 3–4" of a meeting, from the labels the server derived.
String meetingPeriods(AppLocalizations l, CourseMeeting m) =>
    periodRangeName(l, m.fromLabel.isEmpty ? '${m.periodFrom + 1}' : m.fromLabel, m.toLabel.isEmpty ? '${m.periodTo + 1}' : m.toLabel);

/// `Tuesday, periods 3–4 (10:20–12:10)`: the course's own times.
String meetingLabel(AppLocalizations l, CourseMeeting m) {
  final day = l.weekdayFull(weekdayLabel(l, m.weekday));
  final periods = meetingPeriods(l, m);
  return m.startTime.isEmpty ? '$day $periods' : l.meetingSummary(day, periods, '${m.startTime}–${m.endTime}');
}

class _Row {
  _Row(this.weekday, this.from, this.to, String? location) : location = TextEditingController(text: location ?? '');
  int weekday;
  int from;
  int to;
  final TextEditingController location;
  final key = UniqueKey();

  CourseMeeting toMeeting() => CourseMeeting(weekday: weekday, periodFrom: from, periodTo: to, location: location.text);
}

/// Course settings (owner + TA): the weekly meetings as class-period ranges of the course's table, saved as a
/// whole (SDD §22.10).
class MeetingTimesCard extends ConsumerStatefulWidget {
  const MeetingTimesCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<MeetingTimesCard> createState() => MeetingTimesCardState();
}

class MeetingTimesCardState extends ConsumerState<MeetingTimesCard> {
  final _rows = <_Row>[];
  bool _dirty = false;

  /// Someone else saved while I had unsaved edits (docs/02-SDD.md 9.4.6): my rows are kept, and a notice says so.
  bool _stale = false;
  bool _busy = false;
  Object? _error;
  Map<String, String> _clientFields = const {};

  List<ClassPeriod> get _periods => widget.course.periods.periods;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(MeetingTimesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The server's version (after saving or a reload) replaces the list unless there are unsaved edits.
    if (!_dirty &&
        (!identical(oldWidget.course.meetings, widget.course.meetings) || !identical(oldWidget.course.periods, widget.course.periods))) {
      _reset();
    } else if (_dirty &&
        (!identical(oldWidget.course.meetings, widget.course.meetings) || !identical(oldWidget.course.periods, widget.course.periods))) {
      _stale = true; // build follows
    }
  }

  void _reset() {
    for (final r in _rows) {
      r.location.dispose();
    }
    _rows
      ..clear()
      ..addAll([for (final m in widget.course.meetings) _Row(m.weekday, m.periodFrom, m.periodTo, m.location)]);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.location.dispose();
    }
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _clientFields = const {};
    _error = null;
  });

  /// A new row continues after the last one (same day, the next two periods), or Monday 1–2.
  void _add() => _edit(() {
    final n = _periods.length;
    final last = _rows.isEmpty ? null : _rows.last;
    var from = last == null ? 0 : last.to + 1;
    if (from >= n) from = 0;
    _rows.add(_Row(last?.weekday ?? 1, from, (from + 1).clamp(0, n - 1), null));
  });

  void _remove(int i) => _edit(() => _rows.removeAt(i).location.dispose());

  /// Saves edits still on the card; false when they could not be saved (the card says why).
  Future<bool> saveEdits() async {
    if (_busy) return false;
    if (_dirty) await _save();
    return !_dirty;
  }

  Future<void> _save() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final meetings = [for (final r in _rows) r.toMeeting()];
    final problems = validateMeetings(meetings, ref.read(appConfigProvider).courseMeetingsMax, _periods.length);
    if (problems.isNotEmpty) {
      setState(() => _clientFields = problems);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(coursesRepositoryProvider).replaceMeetings(widget.course.id, meetings);
      _dirty = false;
      _stale = false;
      container
        ..invalidate(courseProvider(widget.course.id))
        ..invalidate(coursesProvider);
      if (mounted) showToast(context, AppLocalizations.of(context).meetingsSaved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, String> get _fields {
    if (_clientFields.isNotEmpty) return _clientFields;
    final e = _error;
    return e is AppError ? e.fields : const {};
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final max = ref.watch(appConfigProvider).courseMeetingsMax;
    final fields = _fields;
    final errorStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error);
    return UCard(
      key: const ValueKey('meetings-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.meetingsTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(l10n.meetingsHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.meetingsEmpty, key: const ValueKey('meetings-empty')),
            ),
          for (var i = 0; i < _rows.length; i++)
            _MeetingRow(
              key: _rows[i].key,
              index: i,
              row: _rows[i],
              periods: _periods,
              enabled: !_busy,
              fields: fields,
              errorStyle: errorStyle,
              onWeekday: (d) => _edit(() => _rows[i].weekday = d),
              onFrom: (p) => _edit(() {
                _rows[i].from = p;
                // Keep the range the right way round.
                if (_rows[i].to < p) _rows[i].to = p;
              }),
              onTo: (p) => _edit(() => _rows[i].to = p),
              onLocation: () => _edit(() {}),
              onRemove: () => _remove(i),
            ),
          if (_stale)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(l10n.meetingsStale, key: const ValueKey('meetings-stale'), style: theme.textTheme.bodySmall),
                    UButton.quiet(
                      key: const ValueKey('meetings-stale-reload'),
                      label: Text(l10n.meetingsStaleReload),
                      onPressed: () => setState(() {
                        _reset();
                        _dirty = false;
                        _stale = false;
                      }),
                    ),
                  ],
                ),
              ),
            ),
          if (fields['meetings'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(ErrorCodeMapper.field(l10n, fields['meetings']!), key: const ValueKey('meetings-error'), style: errorStyle),
            ),
          const SizedBox(height: 8),
          ErrorBanner(error: _error),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UButton.quiet(
                    key: const ValueKey('meeting-add'),
                    icon: AppIcons.plus,
                    label: Text(l10n.meetingsAdd),
                    onPressed: _busy || _rows.length >= max ? null : _add,
                  ),
                  if (_rows.length >= max)
                    Text(l10n.meetingsMax(max), key: const ValueKey('meetings-max'), style: theme.textTheme.bodyMedium),
                ],
              ),
              SubmitButton(key: const ValueKey('meetings-save'), label: l10n.meetingsSave, busy: _busy, onPressed: _save),
            ],
          ),
        ],
      ),
    );
  }
}

class _MeetingRow extends StatelessWidget {
  const _MeetingRow({
    super.key,
    required this.index,
    required this.row,
    required this.periods,
    required this.enabled,
    required this.fields,
    required this.errorStyle,
    required this.onWeekday,
    required this.onFrom,
    required this.onTo,
    required this.onLocation,
    required this.onRemove,
  });

  final int index;
  final _Row row;
  final List<ClassPeriod> periods;
  final bool enabled;
  final Map<String, String> fields;
  final TextStyle? errorStyle;
  final ValueChanged<int> onWeekday;
  final ValueChanged<int> onFrom;
  final ValueChanged<int> onTo;
  final VoidCallback onLocation;
  final VoidCallback onRemove;

  static const _weekdayWidth = 120.0;
  static const _periodWidth = 170.0;

  /// One item per period of the table (label and start or end time); an index beyond the table (the table
  /// was shortened) stays selectable as "Period N" so the row can be fixed.
  List<USelectOption<int>> _items(AppLocalizations l10n, int current, {required bool start}) => [
    for (var p = 0; p < periods.length || p <= current; p++)
      USelectOption(
        p,
        p < periods.length
            ? '${periodName(l10n, periods[p].label)} ${start ? periods[p].startTime : periods[p].endTime}'
            : l10n.periodNth('${p + 1}'),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final i = index;
    String? f(String name) => fields['meetings.$i.$name'];
    final rowErrors = [
      for (final k in [f('weekday'), f('period_from'), f('period_to'), fields['meetings.$i']])
        if (k != null) ErrorCodeMapper.field(l10n, k),
    ];
    return Container(
      key: ValueKey('meeting-row-$i'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
      decoration: BoxDecoration(
        border: Border.all(color: rowErrors.isEmpty ? Theme.of(context).colorScheme.outlineVariant : Theme.of(context).colorScheme.error),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    SizedBox(
                      width: _weekdayWidth,
                      child: USelect<int>(
                        key: ValueKey('meeting-weekday-$i'),
                        value: row.weekday,
                        dense: true,
                        onChanged: enabled ? onWeekday : null,
                        options: [for (final d in weekdayOrder) USelectOption(d, l10n.weekdayFull(weekdayLabel(l10n, d)))],
                      ),
                    ),
                    Semantics(
                      label: l10n.meetingFrom,
                      child: SizedBox(
                        width: _periodWidth,
                        child: USelect<int>(
                          key: ValueKey('meeting-from-$i'),
                          value: row.from,
                          dense: true,
                          onChanged: enabled ? onFrom : null,
                          options: _items(l10n, row.from, start: true),
                        ),
                      ),
                    ),
                    // The dash goes on to the next line with the end, not alone behind the start.
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('–'),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Semantics(
                            label: l10n.meetingTo,
                            child: SizedBox(
                              width: _periodWidth,
                              child: USelect<int>(
                                key: ValueKey('meeting-to-$i'),
                                value: row.to,
                                dense: true,
                                onChanged: enabled ? onTo : null,
                                options: _items(l10n, row.to, start: false),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              UIconButton(
                key: ValueKey('meeting-remove-$i'),
                tooltip: l10n.meetingRemove,
                icon: AppIcons.trash2,
                onPressed: enabled ? onRemove : null,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: UTextField(
              key: ValueKey('meeting-location-$i'),
              controller: row.location,
              enabled: enabled,
              onChanged: (_) => onLocation(),
              dense: true,
              label: l10n.meetingLocation,
              error: f('location') == null ? null : ErrorCodeMapper.field(l10n, f('location')!),
            ),
          ),
          if (rowErrors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(rowErrors.join('\n'), key: ValueKey('meeting-error-$i'), style: errorStyle),
            ),
        ],
      ),
    );
  }
}

/// Course app bar: the meeting times, read-only, for every member (students have no settings tab).
class MeetingTimesButton extends ConsumerWidget {
  const MeetingTimesButton({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final meetings = ref.watch(courseProvider(courseId)).value?.meetings ?? const [];
    if (meetings.isEmpty) return const SizedBox.shrink();
    return AppBarAction(
      key: const ValueKey('course-meetings'),
      label: l10n.meetingsTitle,
      icon: AppIcons.clock,
      onPressed: () => showUDialog<void>(
        context: context,
        builder: (context) => UDialog(
          title: Text(l10n.meetingsTitle),
          content: SingleChildScrollView(
            child: Column(
              key: const ValueKey('course-meetings-list'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in meetings)
                  URow(
                    padding: EdgeInsets.zero,
                    leading: const Icon(AppIcons.clock),
                    title: Text(meetingLabel(l10n, m)),
                    subtitle: m.location == null || m.location!.isEmpty ? null : Text(m.location!),
                  ),
              ],
            ),
          ),
          actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
        ),
      ),
    );
  }
}
