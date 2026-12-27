import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/duration_field.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_editor_fields.dart';
import '../exam/exam_models.dart' show examLengthText;
import 'activities_repository.dart';
import 'activity_models.dart';

/// T-LIVE-14: pick when a `ready` activity plays itself (and, optionally, for how long). True once anything was saved.
Future<bool> showScheduleDialog(BuildContext context, {required Activity activity}) async {
  var changed = false;
  final saved = await showUDialog<bool>(
    context: context,
    builder: (context) => ScheduleDialog(activity: activity, onChanged: () => changed = true),
  );
  return (saved ?? false) || changed;
}

class ScheduleDialog extends ConsumerStatefulWidget {
  const ScheduleDialog({super.key, required this.activity, this.onChanged});

  /// Its current schedule, if any, is where the dialog starts.
  final Activity activity;

  /// Something is stored although the schedule itself may still fail (a new latest end).
  final VoidCallback? onChanged;

  @override
  ConsumerState<ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends ConsumerState<ScheduleDialog> {
  /// Half an hour from now, whole minute.
  static int _defaultOpenMs() {
    final ms = DateTime.now().add(const Duration(minutes: 30)).millisecondsSinceEpoch;
    return (ms ~/ 60000) * 60000;
  }

  /// Scheduled opening instant (epoch ms); shown and picked on the device's clock.
  late int _openMs = widget.activity.scheduledOpenAt ?? _defaultOpenMs();
  int? _durationSec;
  bool _busy = false;
  Object? _error;

  ExamSettings? get _exam => widget.activity.isExam && (widget.activity.exam?.isPersonal ?? false) ? widget.activity.exam : null;

  /// The latest end of an exam whose time counts from the start: as chosen here, and as stored.
  late int? _latestEnd = _exam?.latestEndAt;
  late int? _storedEnd = _exam?.latestEndAt;
  late bool _scheduled = widget.activity.isScheduled;

  /// The exam would be over when it opens.
  bool get _endPast => _latestEnd != null && _latestEnd! <= _openMs;

  Future<void> _pickDate() async {
    final zone = ref.read(courseZoneProvider(widget.activity.courseId));
    final open = zone.wall(_openMs);
    final today = zone.wall(DateTime.now().millisecondsSinceEpoch);
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showUDatePicker(
      context: context,
      initialDate: open.isBefore(first) ? first : open,
      firstDate: first,
      lastDate: DateTime(first.year + 1, first.month, first.day),
    );
    if (picked == null || !mounted) return;
    setState(() => _openMs = zone.epoch(DateTime(picked.year, picked.month, picked.day, open.hour, open.minute)));
  }

  Future<void> _pickTime() async {
    final zone = ref.read(courseZoneProvider(widget.activity.courseId));
    final open = zone.wall(_openMs);
    final picked = await showUTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(open));
    if (picked == null || !mounted) return;
    setState(() => _openMs = zone.epoch(DateTime(open.year, open.month, open.day, picked.hour, picked.minute)));
  }

  /// The latest end is a setting of the exam, which can only change while nothing is scheduled.
  Future<void> _storeLatestEnd(ActivitiesRepository repo) async {
    final id = widget.activity.id;
    if (_scheduled) {
      await repo.unschedule(id);
      _scheduled = false;
      widget.onChanged?.call();
    }
    final now = await repo.get(id);
    final end = _latestEnd;
    await repo.update(
      id,
      rev: now.rev,
      draft: ActivityDraft.of(now, exam: now.exam?.copyWith(latestEndAt: () => end)),
      items: false,
    );
    _storedEnd = end;
    widget.onChanged?.call();
  }

  Future<void> _save() async {
    if (_endPast) return setState(() => _error = null);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(activitiesRepositoryProvider);
      if (_latestEnd != _storedEnd) await _storeLatestEnd(repo);
      await repo.schedule(
        widget.activity.id,
        openAt: DateTime.fromMillisecondsSinceEpoch(_openMs),
        closeAt: _durationSec == null ? null : DateTime.fromMillisecondsSinceEpoch(_openMs + _durationSec! * 1000),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zone = ref.watch(courseZoneProvider(widget.activity.courseId));
    final exam = _exam;
    final length = widget.activity.durationSec;
    final error = _error;
    final endRefused = error is AppError && error.fields.containsKey('latest_end_at');
    return UDialog(
      title: Text(l10n.actScheduleTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (zone.differs(_openMs))
              Text(
                l10n.zoneCourseTime(zone.courseTime(l10n, _openMs)),
                key: const ValueKey('course-zone-note'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: UButton.secondary(
                    key: const ValueKey('schedule-date'),
                    expand: true,
                    onPressed: _busy ? null : _pickDate,
                    icon: AppIcons.calendar,
                    label: Text(zone.date(_openMs)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: UButton.secondary(
                    key: const ValueKey('schedule-time'),
                    expand: true,
                    onPressed: _busy ? null : _pickTime,
                    icon: AppIcons.clock,
                    label: Text(zone.clock(_openMs)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            DurationField(
              id: 'schedule-duration',
              label: exam == null ? l10n.actScheduleDuration : l10n.examTeachScheduleWhole,
              valueSec: _durationSec,
              onChanged: _busy ? null : (v) => setState(() => _durationSec = v),
            ),
            if (exam != null) ...[
              if (length != null || _latestEnd != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    [
                      if (length != null) l10n.examTeachScheduleEach(examLengthText(l10n, length)),
                      if (_latestEnd != null) l10n.examTeachScheduleEarlier,
                    ].join('\n'),
                    key: const ValueKey('schedule-exam-hint'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              if (exam.latestEndAt != null) ...[
                const SizedBox(height: 16),
                ExamLatestEndField(
                  value: _latestEnd,
                  zone: zone,
                  error: _endPast || endRefused ? l10n.examTeachScheduleEndPast : null,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                          _latestEnd = v;
                          _error = null;
                        }),
                ),
              ],
            ],
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('schedule-save'), label: l10n.save, busy: _busy, onPressed: _save),
      ],
    );
  }
}
