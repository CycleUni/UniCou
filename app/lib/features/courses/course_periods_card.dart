import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../periods/period_models.dart';
import '../periods/period_table_editor.dart';
import '../periods/periods_repository.dart';
import 'course_models.dart';
import 'courses_repository.dart';
import 'meetings_editor.dart' show meetingLabel;

/// What saving a table of [length] periods does to [meetings]: a meeting starting beyond it is removed, one
/// ending beyond it ends at the last period. Null = nothing to change.
List<CourseMeeting>? fitMeetings(List<CourseMeeting> meetings, int length) {
  if (meetings.every((m) => m.periodTo < length)) return null;
  return [
    for (final m in meetings)
      if (m.periodFrom < length)
        CourseMeeting(
          id: m.id,
          weekday: m.weekday,
          periodFrom: m.periodFrom,
          periodTo: math.min(m.periodTo, length - 1),
          location: m.location,
        ),
  ];
}

/// Course settings (owner + TA): the course's class-period table (SDD §22.10) — its source, a custom table
/// started from the current one (or the user's own / the school default), and back to the school default.
///
/// Meetings are stored as period indices, so a shorter table can strand them. Rather than letting the server
/// refuse the save, the editor checks first: when meetings fall outside the new table it lists what would
/// change (removed / ends at the last period) and, once confirmed, sends the adjusted meetings with the table
/// in one `PUT /courses/{cid}/periods`. A refusal anyway (another editor raced us) shows on the editor.
class CoursePeriodsCard extends ConsumerStatefulWidget {
  const CoursePeriodsCard({super.key, required this.course});
  final CourseDetail course;

  @override
  ConsumerState<CoursePeriodsCard> createState() => _CoursePeriodsCardState();
}

class _CoursePeriodsCardState extends ConsumerState<CoursePeriodsCard> {
  bool _busy = false;
  Object? _error;

  void _changed() => ref
    ..invalidate(courseProvider(widget.course.id))
    ..invalidate(coursesProvider);

  Future<bool> _confirmFit(BuildContext context, List<ClassPeriod> periods) async {
    final l10n = AppLocalizations.of(context);
    final n = periods.length;
    final affected = [
      for (final m in widget.course.meetings)
        if (m.periodTo >= n) m,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('course-periods-fit'),
        title: Text(l10n.coursePeriodsFitTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.coursePeriodsFitBody(n)),
              const SizedBox(height: 8),
              for (final m in affected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    m.periodFrom >= n
                        ? l10n.coursePeriodsFitRemove(meetingLabel(l10n, m))
                        : l10n.coursePeriodsFitTrim(meetingLabel(l10n, m), periodName(l10n, periods[n - 1].label)),
                  ),
                ),
              const SizedBox(height: 8),
              Text(l10n.coursePeriodsFitHint, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
          FilledButton(
            key: const ValueKey('course-periods-fit-save'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.coursePeriodsFitSave),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _customise() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(coursesRepositoryProvider);
    final periodsRepo = ref.read(periodsRepositoryProvider);
    final me = ref.read(authStateProvider);
    final c = widget.course;
    final saved = await showPeriodTableEditor(
      context,
      title: l10n.coursePeriodsEditTitle,
      note: l10n.coursePeriodsHint,
      initial: c.periods.periods,
      templates: [
        if (me is SignedIn) PeriodTemplate(id: 'mine', label: l10n.periodsFromMine, load: () async => me.periods.periods),
        PeriodTemplate(id: 'school', label: l10n.periodsFromSchool, load: () async => (await periodsRepo.school()).periods),
      ],
      errorNote: (l10n, e) {
        final meeting = e.fields.entries.where((f) => f.key.startsWith('meetings')).firstOrNull;
        return meeting == null ? null : ErrorCodeMapper.field(l10n, meeting.value);
      },
      confirm: (context, periods) async => fitMeetings(c.meetings, periods.length) == null || await _confirmFit(context, periods),
      onSave: (periods) async {
        await repo.setPeriods(c.id, periods, meetings: fitMeetings(c.meetings, periods.length));
        _changed();
      },
    );
    if (saved && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.periodsSaved)));
  }

  Future<void> _reset() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.coursePeriodsReset, message: l10n.coursePeriodsResetConfirm)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(coursesRepositoryProvider).resetPeriods(widget.course.id);
      _changed();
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
    final table = widget.course.periods;
    final e = _error;
    final refused = e is AppError ? e.fields['periods'] : null;
    return Card(
      key: const ValueKey('course-periods-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.periodsTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(l10n.coursePeriodsHint, style: theme.textTheme.bodySmall),
            PeriodTableOverview(table: table),
            if (refused != null)
              Text(
                refused == 'courses.validation.periodsMeetingOutOfRange'
                    ? l10n.coursePeriodsResetRefused
                    : ErrorCodeMapper.field(l10n, refused),
                key: const ValueKey('course-periods-error'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
              )
            else
              ErrorBanner(error: _error),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (table.source == PeriodSource.course)
                  TextButton(
                    key: const ValueKey('course-periods-reset'),
                    onPressed: _busy ? null : _reset,
                    child: Text(l10n.coursePeriodsReset),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('course-periods-edit'),
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: Text(l10n.coursePeriodsCustomize),
                  onPressed: _busy ? null : _customise,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
