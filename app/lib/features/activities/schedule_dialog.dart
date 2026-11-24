import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import 'activities_repository.dart';
import 'activity_labels.dart';

/// T-LIVE-14: pick when a `ready` activity plays itself (and, optionally, for how long). Pops `true` once saved.
Future<bool> showScheduleDialog(BuildContext context, {required String activityId, int? initialOpenAt}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => ScheduleDialog(activityId: activityId, initialOpenAt: initialOpenAt),
    ) ??
    false;

class ScheduleDialog extends ConsumerStatefulWidget {
  const ScheduleDialog({super.key, required this.activityId, this.initialOpenAt});
  final String activityId;

  /// Epoch ms of the current schedule, if any.
  final int? initialOpenAt;

  @override
  ConsumerState<ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends ConsumerState<ScheduleDialog> {
  /// Taipei wall-clock time (components only); converted with [taipeiEpoch] on save.
  late DateTime _openAt = taipeiWall(widget.initialOpenAt ?? DateTime.now().add(const Duration(minutes: 30)).millisecondsSinceEpoch);
  int? _durationSec;
  bool _busy = false;
  Object? _error;

  String _two(int n) => n.toString().padLeft(2, '0');
  String get _dateText => '${_openAt.year}-${_two(_openAt.month)}-${_two(_openAt.day)}';
  String get _timeText => '${_two(_openAt.hour)}:${_two(_openAt.minute)}';

  Future<void> _pickDate() async {
    final today = taipeiWall(DateTime.now().millisecondsSinceEpoch);
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _openAt.isBefore(first) ? first : _openAt,
      firstDate: first,
      lastDate: DateTime(first.year + 1, first.month, first.day),
    );
    if (picked == null || !mounted) return;
    setState(() => _openAt = DateTime(picked.year, picked.month, picked.day, _openAt.hour, _openAt.minute));
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_openAt));
    if (picked == null || !mounted) return;
    setState(() => _openAt = DateTime(_openAt.year, _openAt.month, _openAt.day, picked.hour, picked.minute));
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final openMs = taipeiEpoch(_openAt);
      await ref
          .read(activitiesRepositoryProvider)
          .schedule(
            widget.activityId,
            openAt: DateTime.fromMillisecondsSinceEpoch(openMs),
            closeAt: _durationSec == null ? null : DateTime.fromMillisecondsSinceEpoch(openMs + _durationSec! * 1000),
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
    return AlertDialog(
      title: Text(l10n.actScheduleTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.actScheduleZone, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('schedule-date'),
                    onPressed: _busy ? null : _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(_dateText),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('schedule-time'),
                    onPressed: _busy ? null : _pickTime,
                    icon: const Icon(Icons.schedule),
                    label: Text(_timeText),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int?>(
              key: const ValueKey('schedule-duration'),
              initialValue: _durationSec,
              decoration: InputDecoration(labelText: l10n.actScheduleDuration),
              items: [for (final d in durationPresets) DropdownMenuItem(value: d, child: Text(actDurationLabel(l10n, d)))],
              onChanged: _busy ? null : (v) => setState(() => _durationSec = v),
            ),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('schedule-save'), label: l10n.save, busy: _busy, onPressed: _save),
      ],
    );
  }
}
