import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import 'course_models.dart';
import 'courses_repository.dart';

/// Location limit of the backend schema (`courses.validation.meetingLocationTooLong`).
const meetingLocationMax = 50;

/// The checks `PUT /courses/{cid}/meetings` makes, with the same field names and keys, so client and
/// server problems show in the same place: end after start, no overlap on a day (touching is fine),
/// at most [max] meetings.
Map<String, String> validateMeetings(List<CourseMeeting> meetings, int max) {
  final f = <String, String>{};
  if (meetings.length > max) f['meetings'] = 'courses.validation.meetingsTooMany';
  for (var i = 0; i < meetings.length; i++) {
    final m = meetings[i];
    if (m.endMinute <= m.startMinute) f['meetings.$i.end_time'] = 'courses.validation.meetingEndBeforeStart';
    if ((m.location ?? '').trim().length > meetingLocationMax) f['meetings.$i.location'] = 'courses.validation.meetingLocationTooLong';
  }
  for (var i = 0; i < meetings.length; i++) {
    for (var j = 0; j < i; j++) {
      final a = meetings[i];
      final b = meetings[j];
      if (a.weekday == b.weekday && a.startMinute < b.endMinute && b.startMinute < a.endMinute) {
        f.putIfAbsent('meetings.$i', () => 'courses.validation.meetingsOverlap');
        break;
      }
    }
  }
  return f;
}

/// `週一 10:00–12:00`.
String meetingLabel(AppLocalizations l, CourseMeeting m) => '${l.weekdayFull(weekdayLabel(l, m.weekday))} ${m.startTime}–${m.endTime}';

class _Row {
  _Row(this.weekday, this.start, this.end, String? location) : location = TextEditingController(text: location ?? '');
  int weekday;
  int start;
  int end;
  final TextEditingController location;
  final key = UniqueKey();

  CourseMeeting toMeeting() => CourseMeeting(weekday: weekday, startTime: hhmmOf(start), endTime: hhmmOf(end), location: location.text);
}

/// Course settings (owner + TA): the weekly meeting times, saved as a whole (SDD §22.10).
class MeetingTimesCard extends ConsumerStatefulWidget {
  const MeetingTimesCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<MeetingTimesCard> createState() => _MeetingTimesCardState();
}

class _MeetingTimesCardState extends ConsumerState<MeetingTimesCard> {
  final _rows = <_Row>[];
  bool _dirty = false;
  bool _busy = false;
  Object? _error;
  Map<String, String> _clientFields = const {};

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(MeetingTimesCard old) {
    super.didUpdateWidget(old);
    // The server's version (after saving or a reload) replaces the list unless there are unsaved edits.
    if (!_dirty && !identical(old.course.meetings, widget.course.meetings)) _reset();
  }

  void _reset() {
    for (final r in _rows) {
      r.location.dispose();
    }
    _rows
      ..clear()
      ..addAll([for (final m in widget.course.meetings) _Row(m.weekday, m.startMinute, m.endMinute, m.location)]);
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

  void _add() => _edit(() {
    final last = _rows.isEmpty ? null : _rows.last;
    var start = last?.end ?? 9 * 60;
    if (start > 22 * 60) start = 9 * 60;
    _rows.add(_Row(last?.weekday ?? 1, start, (start + 60).clamp(0, 23 * 60 + 59), null));
  });

  void _remove(int i) => _edit(() => _rows.removeAt(i).location.dispose());

  Future<void> _pickTime(int i, {required bool start}) async {
    final r = _rows[i];
    final m = start ? r.start : r.end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: start ? AppLocalizations.of(context).meetingStart : AppLocalizations.of(context).meetingEnd,
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null || !mounted) return;
    _edit(() {
      final v = picked.hour * 60 + picked.minute;
      if (start) {
        r.start = v;
      } else {
        r.end = v;
      }
    });
  }

  Future<void> _save() async {
    final meetings = [for (final r in _rows) r.toMeeting()];
    final problems = validateMeetings(meetings, ref.read(appConfigProvider).courseMeetingsMax);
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
      ref
        ..invalidate(courseProvider(widget.course.id))
        ..invalidate(coursesProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).meetingsSaved)));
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
    final errorStyle = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error);
    return Card(
      key: const ValueKey('meetings-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.meetingsTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(l10n.meetingsHint, style: theme.textTheme.bodySmall),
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
                enabled: !_busy,
                fields: fields,
                errorStyle: errorStyle,
                onWeekday: (d) => _edit(() => _rows[i].weekday = d),
                onPickStart: () => _pickTime(i, start: true),
                onPickEnd: () => _pickTime(i, start: false),
                onLocation: () => _edit(() {}),
                onRemove: () => _remove(i),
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
                    TextButton.icon(
                      key: const ValueKey('meeting-add'),
                      icon: const Icon(Icons.add),
                      label: Text(l10n.meetingsAdd),
                      onPressed: _busy || _rows.length >= max ? null : _add,
                    ),
                    if (_rows.length >= max)
                      Text(l10n.meetingsMax(max), key: const ValueKey('meetings-max'), style: theme.textTheme.bodySmall),
                  ],
                ),
                SubmitButton(key: const ValueKey('meetings-save'), label: l10n.meetingsSave, busy: _busy, onPressed: _save),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MeetingRow extends StatelessWidget {
  const _MeetingRow({
    super.key,
    required this.index,
    required this.row,
    required this.enabled,
    required this.fields,
    required this.errorStyle,
    required this.onWeekday,
    required this.onPickStart,
    required this.onPickEnd,
    required this.onLocation,
    required this.onRemove,
  });

  final int index;
  final _Row row;
  final bool enabled;
  final Map<String, String> fields;
  final TextStyle? errorStyle;
  final ValueChanged<int> onWeekday;
  final VoidCallback onPickStart;
  final VoidCallback onPickEnd;
  final VoidCallback onLocation;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final i = index;
    String? f(String name) => fields['meetings.$i.$name'];
    final rowErrors = [
      for (final k in [f('weekday'), f('start_time'), f('end_time'), fields['meetings.$i']])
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
              DropdownButton<int>(
                key: ValueKey('meeting-weekday-$i'),
                value: row.weekday,
                underline: const SizedBox.shrink(),
                onChanged: enabled ? (d) => d == null ? null : onWeekday(d) : null,
                items: [for (final d in weekdayOrder) DropdownMenuItem(value: d, child: Text(l10n.weekdayFull(weekdayLabel(l10n, d))))],
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      key: ValueKey('meeting-start-$i'),
                      onPressed: enabled ? onPickStart : null,
                      child: Semantics(label: l10n.meetingStart, child: Text(hhmmOf(row.start))),
                    ),
                    const Text('–'),
                    TextButton(
                      key: ValueKey('meeting-end-$i'),
                      onPressed: enabled ? onPickEnd : null,
                      child: Semantics(label: l10n.meetingEnd, child: Text(hhmmOf(row.end))),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('meeting-remove-$i'),
                tooltip: l10n.meetingRemove,
                icon: const Icon(Icons.delete_outline),
                onPressed: enabled ? onRemove : null,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextField(
              key: ValueKey('meeting-location-$i'),
              controller: row.location,
              enabled: enabled,
              onChanged: (_) => onLocation(),
              decoration: InputDecoration(
                isDense: true,
                labelText: l10n.meetingLocation,
                errorText: f('location') == null ? null : ErrorCodeMapper.field(l10n, f('location')!),
              ),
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
    return IconButton(
      key: const ValueKey('course-meetings'),
      tooltip: l10n.meetingsTitle,
      icon: const Icon(Icons.schedule),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.meetingsTitle),
          content: SingleChildScrollView(
            child: Column(
              key: const ValueKey('course-meetings-list'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in meetings)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.schedule),
                    title: Text(meetingLabel(l10n, m)),
                    subtitle: m.location == null || m.location!.isEmpty ? null : Text(m.location!),
                  ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.close))],
        ),
      ),
    );
  }
}
