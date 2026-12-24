import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../courses/course_models.dart';
import '../friends/friends_repository.dart' show FriendsState, friendsSeedProvider;
import '../periods/period_models.dart';

/// A class the user added to their own timetable (SDD §22.10, `GET|PUT /me/timetable`): anything their joined
/// courses do not cover. A period range of the user's own table, like a course meeting.
class PersonalEntry {
  const PersonalEntry({required this.title, required this.meeting, this.teacher});

  factory PersonalEntry.fromJson(Map<String, dynamic> j) =>
      PersonalEntry(title: j['title'] as String? ?? '', teacher: j['teacher'] as String?, meeting: CourseMeeting.fromJson(j));

  final String title;
  final String? teacher;
  final CourseMeeting meeting;

  String get id => meeting.id;

  Map<String, dynamic> toJson() => {
    'title': title,
    'weekday': meeting.weekday,
    'period_from': meeting.periodFrom,
    'period_to': meeting.periodTo,
    'location': meeting.location,
    'teacher': teacher,
  };
}

class PersonalTimetableRepository {
  PersonalTimetableRepository(this._api);
  final ApiClient _api;

  /// With [withFriends] the answer also carries the friends list (`friends`), returned as the second value.
  Future<(List<PersonalEntry>, Map<String, dynamic>?)> listWithFriends() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/timetable', queryParameters: {'friends': '1'});
    final f = res.data?['friends'];
    return (_entries(res.data), f is Map ? Map<String, dynamic>.from(f) : null);
  });

  Future<List<PersonalEntry>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/timetable');
    return _entries(res.data);
  });

  /// Replaces the whole list; answers with the saved one (ids and derived times).
  Future<List<PersonalEntry>> replace(List<PersonalEntry> entries) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/me/timetable',
      data: {
        'entries': [for (final e in entries) e.toJson()],
      },
    );
    return _entries(res.data);
  });

  static List<PersonalEntry> _entries(Map<String, dynamic>? data) => [
    for (final e in (data?['entries'] as List<dynamic>? ?? const [])) PersonalEntry.fromJson(Map<String, dynamic>.from(e as Map)),
  ];
}

final personalTimetableRepositoryProvider = Provider((ref) => PersonalTimetableRepository(ref.watch(apiClientProvider)));

/// The signed-in user's own entries; a different user starts from scratch.
final personalTimetableProvider = FutureProvider<List<PersonalEntry>>((ref) async {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  // The friends list comes with it (the timetable page shows both): friendsProvider takes it instead of asking.
  final (entries, friends) = await ref.watch(personalTimetableRepositoryProvider).listWithFriends();
  if (friends != null && ref.mounted) ref.read(friendsSeedProvider.notifier).offer(FriendsState.fromJson(friends));
  return entries;
}, retry: noRetry);

/// Add ([existing] null) or edit / delete one entry; the whole list is saved. Returns true when saved.
Future<bool> showPersonalEntryEditor(BuildContext context, {PersonalEntry? existing, int? weekday}) async =>
    await showUDialog<bool>(
      context: context,
      builder: (_) => _PersonalEntryDialog(existing: existing, weekday: weekday),
    ) ??
    false;

class _PersonalEntryDialog extends ConsumerStatefulWidget {
  const _PersonalEntryDialog({this.existing, this.weekday});
  final PersonalEntry? existing;
  final int? weekday;

  @override
  ConsumerState<_PersonalEntryDialog> createState() => _PersonalEntryDialogState();
}

class _PersonalEntryDialogState extends ConsumerState<_PersonalEntryDialog> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _location = TextEditingController(text: widget.existing?.meeting.location ?? '');
  late final _teacher = TextEditingController(text: widget.existing?.teacher ?? '');
  late int _weekday = widget.existing?.meeting.weekday ?? widget.weekday ?? 1;
  late int _from = widget.existing?.meeting.periodFrom ?? 0;
  late int _to = widget.existing?.meeting.periodTo ?? 0;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _teacher.dispose();
    super.dispose();
  }

  PeriodTable get _periods => switch (ref.read(authStateProvider)) {
    final SignedIn me => me.periods,
    _ => PeriodTable.builtin,
  };

  Future<void> _save({bool delete = false}) async {
    final l10n = AppLocalizations.of(context);
    if (delete) {
      final ok = await confirm(
        context,
        title: l10n.ttPersonalDelete,
        message: l10n.ttPersonalDeleteConfirm(widget.existing!.title),
        confirmLabel: l10n.delete,
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final repo = ref.read(personalTimetableRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final current = await ref.read(personalTimetableProvider.future);
      final edited = PersonalEntry(
        title: _title.text.trim(),
        teacher: _teacher.text.trim().isEmpty ? null : _teacher.text.trim(),
        meeting: CourseMeeting(weekday: _weekday, periodFrom: _from, periodTo: _to, location: _location.text.trim()),
      );
      final id = widget.existing?.id;
      final next = [
        for (final e in current)
          if (e.id != id) e else if (!delete) edited,
        if (id == null) edited,
      ];
      await repo.replace(next);
      container.invalidate(personalTimetableProvider);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _periodText(AppLocalizations l, ClassPeriod p, {required bool start}) =>
      l.labelWithNote(periodName(l, p.label), start ? p.startTime : p.endTime);

  /// The collapsed field: the same period and time on one line, without the wide brackets, so a phone-width
  /// half-row still shows the time rather than wrapping it away.
  String _periodShort(AppLocalizations l, ClassPeriod p, {required bool start}) =>
      '${periodName(l, p.label)} ${start ? p.startTime : p.endTime}';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final periods = _periods.periods;
    final last = periods.isEmpty ? 0 : periods.length - 1;
    return UDialog(
      key: const ValueKey('personal-entry-dialog'),
      title: Text(widget.existing == null ? l10n.ttPersonalAdd : l10n.ttPersonalEdit),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UTextField(
              key: const ValueKey('personal-title'),
              controller: _title,
              autofocus: widget.existing == null,
              maxLength: 100,
              label: l10n.ttPersonalTitle,
              onChanged: (_) => setState(() {}),
            ),
            USelect<int>(
              key: const ValueKey('personal-weekday'),
              value: _weekday,
              label: l10n.ttPersonalWeekday,
              options: [for (final d in weekdayOrder) USelectOption(d, l10n.weekdayFull(weekdayLabel(l10n, d)))],
              onChanged: _busy ? null : (v) => setState(() => _weekday = v),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: USelect<int>(
                    key: const ValueKey('personal-from'),
                    value: _from.clamp(0, last),
                    label: l10n.ttPersonalFrom,
                    options: [
                      for (var i = 0; i < periods.length; i++)
                        USelectOption(i, _periodText(l10n, periods[i], start: true), short: _periodShort(l10n, periods[i], start: true)),
                    ],
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                            _from = v;
                            if (_to < _from) _to = _from;
                          }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: USelect<int>(
                    key: ValueKey('personal-to-$_from'),
                    value: _to.clamp(_from, last),
                    label: l10n.ttPersonalTo,
                    options: [
                      for (var i = _from; i < periods.length; i++)
                        USelectOption(i, _periodText(l10n, periods[i], start: false), short: _periodShort(l10n, periods[i], start: false)),
                    ],
                    onChanged: _busy ? null : (v) => setState(() => _to = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            UTextField(key: const ValueKey('personal-location'), controller: _location, maxLength: 50, label: l10n.ttPersonalLocation),
            UTextField(key: const ValueKey('personal-teacher'), controller: _teacher, maxLength: 50, label: l10n.ttPersonalTeacher),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        if (widget.existing != null)
          UButton(
            key: const ValueKey('personal-delete'),
            variant: UButtonVariant.dangerQuiet,
            onPressed: _busy ? null : () => _save(delete: true),
            label: Text(l10n.ttPersonalDelete),
          ),
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('personal-save'),
          onPressed: _busy || _title.text.trim().isEmpty ? null : _save,
          label: Text(l10n.save),
        ),
      ],
    );
  }
}
