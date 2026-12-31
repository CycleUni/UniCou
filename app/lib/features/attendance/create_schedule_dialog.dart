import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/platform/location.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import 'attendance_defaults.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'location_problem_text.dart';
import 'show_on_home_switch.dart';

/// Backend limits (POLICY.ATT_SCHEDULE_MAX_SESSIONS, SCHEDULE_MAX_SPAN_DAYS): checked here too so the
/// teacher sees the problem before sending.
const scheduleMaxSessions = 120;
const scheduleMaxSpanDays = 366;

/// Dates from [start] to [end] (inclusive, local calendar days) whose weekday (0 = Sunday) is in [weekdays]. With [at]
/// and [now], a day whose time has already passed is left out, as the server does.
int countScheduleDates(DateTime start, DateTime end, Set<int> weekdays, {TimeOfDay? at, DateTime? now}) {
  var n = 0;
  for (var d = DateTime(start.year, start.month, start.day); !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) {
    if (at != null && now != null && !DateTime(d.year, d.month, d.day, at.hour, at.minute).isAfter(now)) continue;
    if (weekdays.contains(d.weekday % 7)) n++;
  }
  return n;
}

/// T-ATT-09: a weekly pattern of quick / GPS sheets that open by themselves. GPS schedules take the
/// teacher's current position as every sheet's center (nobody is at the device when they open, D-03).
Future<AttendanceSchedule?> showCreateScheduleDialog(BuildContext context, {required String courseId}) => showUDialog<AttendanceSchedule>(
  context: context,
  builder: (_) => _CreateScheduleDialog(courseId: courseId),
);

class _CreateScheduleDialog extends ConsumerStatefulWidget {
  const _CreateScheduleDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_CreateScheduleDialog> createState() => _CreateScheduleDialogState();
}

class _CreateScheduleDialogState extends ConsumerState<_CreateScheduleDialog> {
  late final CourseZone _zone = ref.read(courseZoneProvider(widget.courseId));
  String _mode = 'quick';
  late final AppConfig _cfg = ref.read(appConfigProvider);
  late final AttendanceDefaults _defaults = initialAttendanceDefaults(ref);
  late final _onTime = TextEditingController(text: '${_defaults.onTimeMin ?? _cfg.attOnTimeMinDefault}');
  late final _late = TextEditingController(text: '${_defaults.lateMin ?? _cfg.attLateMinDefault}');
  late double _radius = _cfg.gpsRadiusDefault.toDouble();
  late bool _recordLate = _defaults.recordLate;
  late bool _codeRequired = _defaults.codeRequired;
  late bool _showOnHome = initialShowOnHome(ref);
  bool _autoOpen = false;
  late DateTime _start = _today();
  // About one semester of weekly classes.
  late DateTime _end = DateTime(_start.year, _start.month, _start.day + 7 * 18 - 1);
  late final Set<int> _weekdays = {_start.weekday % 7};
  TimeOfDay _time = const TimeOfDay(hour: 8, minute: 10);
  bool _busy = false;
  Object? _error;
  LocationProblem? _locationProblem;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// The wall clock of the class, which the days and the time of a schedule are in (as the pickers give theirs: without a zone).
  DateTime _now() => _zone.courseWall(DateTime.now().millisecondsSinceEpoch);

  DateTime _today() {
    final n = _now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    _onTime.dispose();
    _late.dispose();
    super.dispose();
  }

  int get _count => countScheduleDates(_start, _end, _weekdays, at: _time, now: _now());
  bool get _tooLong => _end.difference(_start).inDays > scheduleMaxSpanDays;

  /// The local reason the form cannot be sent, or null.
  String? _problem(AppLocalizations l10n) {
    if (_tooLong) return l10n.attScheduleRangeTooLong(scheduleMaxSpanDays);
    if (_count == 0) return l10n.attScheduleNoDays;
    if (_count > scheduleMaxSessions) return l10n.attScheduleTooMany(scheduleMaxSessions);
    return null;
  }

  String get _timeText => '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

  Future<void> _pickDate({required bool start}) async {
    final first = _today();
    final current = start ? _start : _end;
    final picked = await showUDatePicker(
      context: context,
      initialDate: current.isBefore(first) ? first : current,
      firstDate: first,
      lastDate: DateTime(first.year + 2, first.month, first.day),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _start = picked;
        if (_end.isBefore(_start)) _end = _start;
      } else {
        _end = picked.isBefore(_start) ? _start : picked;
      }
    });
  }

  Future<void> _pickTime() async {
    final picked = await showUTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
      _locationProblem = null;
    });
    try {
      final center = _mode == 'gps' ? await ref.read(locationServiceProvider).current() : null;
      final onTimeMin = int.tryParse(_onTime.text) ?? _cfg.attOnTimeMinDefault;
      final lateMin = int.tryParse(_late.text) ?? _cfg.attLateMinDefault;
      final created = await ref
          .read(attendanceRepositoryProvider)
          .createSchedule(
            widget.courseId,
            ScheduleInput(
              mode: _mode,
              startDate: isoDate(_start),
              endDate: isoDate(_end),
              weekdays: _weekdays.toList()..sort(),
              timeOfDay: _timeText,
              timezone: _zone.name,
              onTimeMin: onTimeMin,
              lateMin: lateMin,
              recordLate: _recordLate,
              codeRequired: _codeRequired,
              radiusM: _mode == 'gps' ? _radius.round() : null,
              center: center,
              showOnHome: _showOnHome,
              autoOpen: _autoOpen,
            ),
            idempotencyKey: _createKey.value,
          );
      _createKey.rotate();
      rememberShowOnHome(ref, _showOnHome);
      rememberAttendanceDefaults(
        ref,
        AttendanceDefaults(onTimeMin: onTimeMin, lateMin: lateMin, recordLate: _recordLate, codeRequired: _codeRequired),
      );
      if (mounted) Navigator.of(context).pop(created);
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationProblem = e.problem);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    final problem = _problem(l10n);
    return UDialog(
      title: Text(l10n.attScheduleNew),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: UFormColumn(
          children: [
            UFieldFrame(
              helper: _mode == 'gps' ? l10n.attScheduleGpsHint : l10n.attModeQuickHint,
              child: USegmented<String>(
                key: const ValueKey('schedule-mode'),
                segments: [
                  for (final m in const ['quick', 'gps']) USegment(value: m, label: attModeLabel(l10n, m)),
                ],
                selected: _mode,
                onChanged: _busy ? null : (m) => setState(() => _mode = m),
              ),
            ),
            UFieldRow(
              children: [
                UPickerField(
                  key: const ValueKey('schedule-start'),
                  label: l10n.attScheduleStartDate,
                  value: isoDate(_start),
                  icon: AppIcons.calendar,
                  error: err('start_date'),
                  onTap: _busy ? null : () => _pickDate(start: true),
                ),
                UPickerField(
                  key: const ValueKey('schedule-end'),
                  label: l10n.attScheduleEndDate,
                  value: isoDate(_end),
                  icon: AppIcons.calendar,
                  error: err('end_date'),
                  onTap: _busy ? null : () => _pickDate(start: false),
                ),
                UPickerField(
                  key: const ValueKey('schedule-time'),
                  label: l10n.attScheduleTime,
                  value: _timeText,
                  icon: AppIcons.clock,
                  error: err('time_of_day'),
                  onTap: _busy ? null : _pickTime,
                ),
              ],
            ),
            UFieldFrame(
              label: l10n.attScheduleWeekdays,
              helper: l10n.attScheduleTimezoneNote(_zone.city(l10n)),
              error: err('weekdays'),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in weekdayOrder)
                    UChip(
                      key: ValueKey('weekday-$d'),
                      label: weekdayLabel(l10n, d),
                      selected: _weekdays.contains(d),
                      onSelected: _busy ? null : (on) => setState(() => on ? _weekdays.add(d) : _weekdays.remove(d)),
                    ),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: UTextField(
                    key: const ValueKey('schedule-on-time-min'),
                    controller: _onTime,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    label: l10n.attOnTimeMin,
                    suffixText: l10n.minutesUnit,
                    error: err('on_time_min'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: UTextField(
                    key: const ValueKey('schedule-late-min'),
                    controller: _late,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    label: l10n.attLateMin,
                    suffixText: l10n.minutesUnit,
                    error: err('late_min'),
                  ),
                ),
              ],
            ),
            USwitchRow(
              key: const ValueKey('schedule-auto-open'),
              value: _autoOpen,
              onChanged: _busy ? null : (v) => setState(() => _autoOpen = v),
              title: Text(l10n.attScheduleAutoOpen),
              subtitle: Text(l10n.attScheduleAutoOpenHint),
            ),
            USwitchRow(
              value: _recordLate,
              onChanged: _busy ? null : (v) => setState(() => _recordLate = v),
              title: Text(l10n.attRecordLate),
            ),
            USwitchRow(
              key: const ValueKey('schedule-code-required'),
              value: _codeRequired,
              onChanged: _busy ? null : (v) => setState(() => _codeRequired = v),
              title: Text(l10n.attCodeRequired),
              subtitle: Text(l10n.attCodeRequiredHint),
            ),
            ShowOnHomeSwitch(value: _showOnHome, onChanged: _busy ? null : (v) => setState(() => _showOnHome = v)),
            if (_mode == 'gps') ...[
              UFieldFrame(
                label: l10n.attRadius(_radius.round()),
                child: USlider(
                  key: const ValueKey('schedule-radius'),
                  value: _radius,
                  min: _cfg.gpsRadiusMin.toDouble(),
                  max: _cfg.gpsRadiusMax.toDouble(),
                  divisions: ((_cfg.gpsRadiusMax - _cfg.gpsRadiusMin) / 10).round(),
                  label: '${_radius.round()} m',
                  onChanged: _busy ? null : (v) => setState(() => _radius = v),
                ),
              ),
            ],
            Text(
              problem ?? l10n.attSchedulePreview(_count),
              key: const ValueKey('schedule-preview'),
              style: problem == null ? theme.textTheme.bodyMedium : theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
            ),
            if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
            if (ErrorBanner.shows(_error)) ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(
          key: const ValueKey('create-schedule'),
          label: l10n.attScheduleCreate,
          busy: _busy,
          onPressed: problem == null ? _create : null,
        ),
      ],
    );
  }
}
