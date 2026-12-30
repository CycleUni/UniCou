import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper_tag.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../home/home_repository.dart' show homeProvider;
import 'study_repository.dart' show StudyReminder;
import 'study_section.dart';

List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];

/// An exam date or due date being counted down to.
class StudyEvent {
  const StudyEvent({required this.id, required this.kind, required this.title, required this.at, required this.daysLeft, this.courseTitle});

  factory StudyEvent.fromJson(Map<String, dynamic> j) => StudyEvent(
    id: j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? '',
    title: j['title'] as String? ?? '',
    at: (j['at'] as num?)?.toInt() ?? 0,
    daysLeft: (j['days_left'] as num?)?.toInt() ?? 0,
    courseTitle: j['course_title'] as String?,
  );

  final String id;

  /// `exam` (written down by the student) / `makeup` / `assignment`.
  final String kind;
  final String title;
  final int at;
  final int daysLeft;
  final String? courseTitle;
}

class StudySession {
  const StudySession({required this.startAt, required this.title});

  factory StudySession.fromJson(Map<String, dynamic> j) =>
      StudySession(startAt: (j['start_at'] as num?)?.toInt() ?? 0, title: j['title'] as String? ?? '');

  final int startAt;
  final String title;
}

/// `GET /me/study-plan` (SDD §22.52.3).
class StudyPlan {
  const StudyPlan({this.reminder = const StudyReminder(enabled: false, hour: 19), this.events = const [], this.sessions = const []});

  factory StudyPlan.fromJson(Map<String, dynamic> j) => StudyPlan(
    reminder: StudyReminder.fromJson(j['reminder'] is Map ? Map<String, dynamic>.from(j['reminder'] as Map) : const {}),
    events: [for (final e in _list(j['events'])) StudyEvent.fromJson(e)],
    sessions: [for (final s in _list(j['sessions'])) StudySession.fromJson(s)],
  );

  final StudyReminder reminder;
  final List<StudyEvent> events;
  final List<StudySession> sessions;
}

class StudyPlanRepository {
  StudyPlanRepository(this._api);
  final ApiClient _api;

  Future<StudyPlan> get() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/study-plan');
    return StudyPlan.fromJson(res.data ?? const {});
  });

  Future<void> addExam(String title, DateTime at) => apiCall(() async {
    await _api.dio.post<Map<String, dynamic>>('/me/study-exams', data: {'title': title, 'exam_at': at.millisecondsSinceEpoch});
  });

  Future<void> deleteExam(String id) => apiCall(() => _api.dio.delete<void>('/me/study-exams/$id'));

  /// The calendar file's text.
  Future<String> calendar() => apiCall(() async => (await _api.dio.get<String>('/me/study-plan.ics')).data ?? '');
}

final studyPlanRepositoryProvider = Provider<StudyPlanRepository>((ref) => StudyPlanRepository(ref.watch(apiClientProvider)));

final studyPlanProvider = FutureProvider.autoDispose<StudyPlan>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(studyPlanRepositoryProvider).get();
}, retry: (_, _) => null);

/// The reminder settings come with the plan (one request for the study page, not two).
final studyReminderProvider = Provider.autoDispose<AsyncValue<StudyReminder>>(
  (ref) => ref.watch(studyPlanProvider).whenData((p) => p.reminder),
);

String daysLeftText(AppLocalizations l10n, int days) => days <= 0 ? l10n.studyToday : l10n.studyDaysLeft(days);

/// Countdown, the suggested sessions, adding an exam date and exporting the lot to a calendar.
class StudyPlanSection extends ConsumerStatefulWidget {
  const StudyPlanSection({super.key, this.top = 0});

  /// Space above the countdown.
  final double top;

  static const sessionsShown = 3;

  /// The least width, at text scale 1, for a heading with a labelled button and a row with its tag beside the text.
  static const wideFrom = 340.0;

  @override
  ConsumerState<StudyPlanSection> createState() => _StudyPlanSectionState();
}

class _StudyPlanSectionState extends ConsumerState<StudyPlanSection> {
  bool _allSessions = false;

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      ref.invalidate(studyPlanProvider);
      ref.invalidate(homeProvider);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    }
  }

  Future<void> _remove(StudyEvent e) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.studyRemoveExam, message: e.title, confirmLabel: l10n.delete, destructive: true)) return;
    if (mounted) await _run(() => ref.read(studyPlanRepositoryProvider).deleteExam(e.id));
  }

  void _add() => showUDialog<void>(context: context, builder: (_) => const _AddExamDialog());

  Future<void> _export() => _run(() async {
    final ics = await ref.read(studyPlanRepositoryProvider).calendar();
    await ref.read(fileSaverProvider)('unicou-study-plan.ics', utf8.encode(ics), 'text/calendar');
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _content(context, narrow: box.maxWidth < MediaQuery.textScalerOf(context).scale(StudyPlanSection.wideFrom)),
  );

  /// [narrow]: little width or large text, where the heading keeps its line and the tag of a row goes under its text.
  Widget _content(BuildContext context, {required bool narrow}) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final plan = ref.watch(studyPlanProvider).value;
    if (plan == null) return const SizedBox.shrink();

    String when(int ms) {
      // Taiwan time, like the timetable and the server's plan.
      final d = taipeiTime(ms);
      return '${dateText(l10n, d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }

    final anyExam = plan.events.any((e) => e.kind == 'exam');

    Widget event(StudyEvent e) {
      final tag = PaperTag(daysLeftText(l10n, e.daysLeft), variant: e.daysLeft <= 3 ? PaperTagVariant.brick : PaperTagVariant.normal);
      // The date is never what a long course name pushes out.
      final details = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [if (e.courseTitle case final course?) Text(course, maxLines: 1), Text(when(e.at))],
      );
      final remove = e.kind == 'exam'
          ? UIconButton(
              key: ValueKey('study-remove-${e.id}'),
              icon: AppIcons.trash2,
              tooltip: l10n.studyRemoveExam,
              onPressed: () => _remove(e),
            )
          // Keeps the tags of all rows in one line down the card.
          : anyExam && !narrow
          ? SizedBox(width: context.ui.minTarget)
          : null;
      return URow(
        key: ValueKey('study-event-${e.id}'),
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        title: Text(e.title),
        subtitle: narrow
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [details, const SizedBox(height: 4), tag])
            : details,
        trailing: narrow
            ? remove
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(width: 8),
                  tag,
                  if (remove != null) ...[const SizedBox(width: 4), remove],
                ],
              ),
      );
    }

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (narrow)
          UIconButton(key: const ValueKey('study-add-exam'), icon: AppIcons.plus, tooltip: l10n.studyAddExam, onPressed: _add)
        else
          UButton.quiet(
            key: const ValueKey('study-add-exam'),
            compact: true,
            icon: AppIcons.plus,
            onPressed: _add,
            label: Text(l10n.studyAddExam),
          ),
        if (plan.events.isNotEmpty)
          UIconButton(key: const ValueKey('study-ics'), icon: AppIcons.calendar, tooltip: l10n.studyAddToCalendar, onPressed: _export),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudySection(
          title: l10n.studyCountdown,
          top: widget.top,
          action: actions,
          rows: [
            if (plan.events.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(l10n.studyCountdownEmpty, style: text.bodyMedium),
              ),
            for (final e in plan.events) event(e),
          ],
        ),
        if (plan.sessions.isNotEmpty)
          StudySection(
            title: l10n.studySessions,
            top: StudySection.gap,
            rows: [
              for (final s in _allSessions ? plan.sessions : plan.sessions.take(StudyPlanSection.sessionsShown))
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text('${when(s.startAt)} · ${s.title}', style: text.bodyMedium),
                ),
              if (plan.sessions.length > StudyPlanSection.sessionsShown)
                StudyShowAll(
                  key: const ValueKey('study-sessions-all'),
                  count: plan.sessions.length,
                  all: _allSessions,
                  onPressed: () => setState(() => _allSessions = !_allSessions),
                ),
            ],
          ),
      ],
    );
  }
}

class _AddExamDialog extends ConsumerStatefulWidget {
  const _AddExamDialog();

  @override
  ConsumerState<_AddExamDialog> createState() => _AddExamDialogState();
}

class _AddExamDialogState extends ConsumerState<_AddExamDialog> {
  final _title = TextEditingController();
  DateTime? _date;
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  Object? _error;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final d = _date!;
    setState(() => _saving = true);
    try {
      // What was picked is Taiwan time, whatever the device is set to.
      final at = DateTime.utc(d.year, d.month, d.day, _time.hour - 8, _time.minute);
      await ref.read(studyPlanRepositoryProvider).addExam(_title.text.trim(), at);
      ref.invalidate(studyPlanProvider);
      ref.invalidate(homeProvider);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final date = _date;
    return UDialog(
      title: Text(l10n.studyAddExam),
      scrollable: true,
      content: UFormColumn(
        children: [
          UTextField(
            key: const ValueKey('study-exam-title'),
            controller: _title,
            label: l10n.studyExamName,
            maxLength: 100,
            onChanged: (_) => setState(() {}),
          ),
          UFieldRow(
            children: [
              UPickerField(
                key: const ValueKey('study-exam-date'),
                label: l10n.fieldDate,
                hint: l10n.studyExamDate,
                value: date == null ? null : dateText(l10n, date),
                icon: AppIcons.calendar,
                onTap: () async {
                  final now = DateTime.now();
                  final picked = await showUDatePicker(
                    context: context,
                    initialDate: date ?? now.add(const Duration(days: 7)),
                    firstDate: now,
                    lastDate: now.add(const Duration(days: 365)),
                  );
                  if (picked != null && mounted) setState(() => _date = picked);
                },
              ),
              UPickerField(
                label: l10n.fieldTime,
                value: '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
                icon: AppIcons.clock,
                onTap: () async {
                  final picked = await showUTimePicker(context: context, initialTime: _time, minuteStep: 5);
                  if (picked != null && mounted) setState(() => _time = picked);
                },
              ),
            ],
          ),
          if (_error != null) ...[ErrorBanner(error: _error)],
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('study-exam-save'),
          busy: _saving,
          onPressed: _title.text.trim().isEmpty || date == null ? null : _save,
          label: Text(l10n.save),
        ),
      ],
    );
  }
}
