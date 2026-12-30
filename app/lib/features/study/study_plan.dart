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
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../home/home_repository.dart' show homeProvider;
import 'study_repository.dart' show StudyReminder;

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
class StudyPlanSection extends ConsumerWidget {
  const StudyPlanSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final plan = ref.watch(studyPlanProvider).value;
    if (plan == null) return const SizedBox.shrink();

    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
        ref.invalidate(studyPlanProvider);
        ref.invalidate(homeProvider);
      } on Object catch (e) {
        if (context.mounted) showToast(context, ErrorCodeMapper.describe(context, e));
      }
    }

    String when(int ms) {
      // Taiwan time, like the timetable and the server's plan.
      final d = taipeiTime(ms);
      return '${dateText(l10n, d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.studyCountdown, style: text.titleMedium),
        if (plan.events.isEmpty) Text(l10n.studyCountdownEmpty, style: text.bodyMedium),
        if (plan.events.isNotEmpty) const SizedBox(height: 12),
        for (final (i, e) in plan.events.indexed)
          UListRow(
            key: ValueKey('study-event-${e.id}'),
            first: i == 0,
            title: Text('${e.title} · ${daysLeftText(l10n, e.daysLeft)}'),
            subtitle: Text([?e.courseTitle, when(e.at)].join('\n')),
            trailing: e.kind == 'exam'
                ? UIconButton(
                    key: ValueKey('study-remove-${e.id}'),
                    icon: AppIcons.trash2,
                    tooltip: l10n.studyRemoveExam,
                    onPressed: () async {
                      if (!await confirm(
                        context,
                        title: l10n.studyRemoveExam,
                        message: e.title,
                        confirmLabel: l10n.delete,
                        destructive: true,
                      )) {
                        return;
                      }
                      if (context.mounted) await run(() => ref.read(studyPlanRepositoryProvider).deleteExam(e.id));
                    },
                  )
                : null,
          ),
        if (plan.sessions.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(l10n.studySessions, style: text.titleSmall),
          const SizedBox(height: 12),
          for (final (i, s) in plan.sessions.take(7).indexed)
            UListRow(first: i == 0, dense: true, title: Text('${when(s.startAt)} · ${s.title}')),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton.secondary(
              key: const ValueKey('study-add-exam'),
              icon: AppIcons.plus,
              onPressed: () => showUDialog<void>(context: context, builder: (_) => const _AddExamDialog()),
              label: Text(l10n.studyAddExam),
            ),
            if (plan.events.isNotEmpty)
              UButton.quiet(
                key: const ValueKey('study-ics'),
                icon: AppIcons.calendar,
                onPressed: () => run(() async {
                  final ics = await ref.read(studyPlanRepositoryProvider).calendar();
                  await ref.read(fileSaverProvider)('unicou-study-plan.ics', utf8.encode(ics), 'text/calendar');
                }),
                label: Text(l10n.studyAddToCalendar),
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
