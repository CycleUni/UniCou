import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/account_provider.dart';
import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/storage/page_cache.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../courses/course_models.dart';
import '../friends/friends_repository.dart' show FriendsState, friendsSeedProvider;
import '../periods/period_models.dart';

/// A class the user added to their own timetable (SDD §22.10, `GET /me/timetable`, written one at a time): anything their joined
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

/// A hand-added class as it was before an edit or its deletion (`GET /me/timetable/history`), kept for 30 days.
class TimetableVersion {
  const TimetableVersion({required this.entry, required this.deleted, required this.removedAt, required this.restorableUntil});

  factory TimetableVersion.fromJson(Map<String, dynamic> j) => TimetableVersion(
    entry: PersonalEntry.fromJson(j),
    deleted: j['action'] == 'delete',
    removedAt: (j['removed_at'] as num).toInt(),
    restorableUntil: (j['restorable_until'] as num).toInt(),
  );

  /// Its id is the version's.
  final PersonalEntry entry;
  final bool deleted;
  final int removedAt;
  final int restorableUntil;

  String get id => entry.id;
}

/// The user's own classes, and whether any was edited or deleted that can still be put back: the history is offered only then.
typedef OwnTimetable = ({List<PersonalEntry> entries, bool hasHistory});

/// A `GET /me/timetable` answer, or the copy kept of one. A server that does not say yet may have something to put back.
OwnTimetable ownTimetableFromJson(Map<String, dynamic>? json) =>
    (entries: PersonalTimetableRepository._entries(json), hasHistory: json?['has_history'] as bool? ?? true);

class PersonalTimetableRepository {
  PersonalTimetableRepository(this._api);
  final ApiClient _api;

  /// The answer also carries the friends list (`friends`), returned as the second value. [onAnswer] gets the answer as it was
  /// sent, once it is known to be readable.
  Future<(OwnTimetable, Map<String, dynamic>?)> listWithFriends({void Function(Map<String, dynamic> json)? onAnswer}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/timetable', queryParameters: {'friends': '1'});
    final f = res.data?['friends'];
    final own = ownTimetableFromJson(res.data);
    if (res.data case final json?) onAnswer?.call(json);
    return (own, f is Map ? Map<String, dynamic>.from(f) : null);
  });

  Future<List<PersonalEntry>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/timetable');
    return _entries(res.data);
  });

  // One class at a time: the whole list would undo what an AI tool, or another device, wrote meanwhile.
  Future<void> add(PersonalEntry e) => apiCall(() => _api.dio.post<void>('/me/timetable/entries', data: e.toJson()));

  Future<void> edit(String id, PersonalEntry e) => apiCall(() => _api.dio.put<void>('/me/timetable/entries/$id', data: e.toJson()));

  Future<void> delete(String id) => apiCall(() => _api.dio.delete<void>('/me/timetable/entries/$id'));

  /// What was edited or deleted in the last 30 days, newest first.
  Future<List<TimetableVersion>> history() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/timetable/history');
    return [
      for (final v in (res.data?['versions'] as List<dynamic>? ?? const [])) TimetableVersion.fromJson(Map<String, dynamic>.from(v as Map)),
    ];
  });

  Future<void> restore(String versionId) => apiCall(() => _api.dio.post<void>('/me/timetable/history/$versionId/restore'));

  static List<PersonalEntry> _entries(Map<String, dynamic>? data) => [
    for (final e in (data?['entries'] as List<dynamic>? ?? const [])) PersonalEntry.fromJson(Map<String, dynamic>.from(e as Map)),
  ];
}

final personalTimetableRepositoryProvider = Provider((ref) => PersonalTimetableRepository(ref.watch(apiClientProvider)));

/// When the hand-added classes were last read, for a return to the App.
final _timetableFreshnessProvider = Provider<PageFreshness<OwnTimetable>>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return PageFreshness();
});

/// The signed-in user's own entries; a different user starts from scratch.
final personalTimetableProvider = AccountFutureProvider<OwnTimetable>((ref) async {
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final cache = ref.read(pageCacheProvider);
  final repo = ref.watch(personalTimetableRepositoryProvider);
  final clock = ref.read(clockProvider);
  final freshness = ref.watch(_timetableFreshnessProvider);
  // Read again on return to the App once old; behind another tab, when it is next looked at.
  final lifecycle = AppLifecycleListener(
    onResume: () {
      if (mayRefreshOnReturn(ref.read(authStateProvider)) && freshness.takeReturn(clock())) ref.invalidateSelf();
    },
  );
  ref.onDispose(lifecycle.dispose);
  return freshness.read(ref, clock(), () async {
    // The friends list comes with it (the timetable page shows both): friendsProvider takes it instead of asking.
    final (own, friends) = await repo.listWithFriends(
      onAnswer: (json) {
        // For the next start (`shownTimetableProvider`). Not for a read that a newer one overtook.
        if (userId != null && ref.mounted) unawaited(cache.write(userId, CacheEntry.timetable, json));
      },
    );
    if (friends != null && ref.mounted) ref.read(friendsSeedProvider.notifier).offer(FriendsState.fromJson(friends));
    return own;
  }, keeps: (_) => true);
}, retry: noRetry);

/// Why a class was refused (its time is taken, the timetable is full, the period is not in the table); null for any other error.
String? personalEntryError(AppLocalizations l10n, Object? e) =>
    e is AppError && e.fields.isNotEmpty ? ErrorCodeMapper.field(l10n, e.fields.values.first) : null;

/// Add ([existing] null) or edit / delete one entry. Returns true when saved.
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
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final edited = PersonalEntry(
        title: _title.text.trim(),
        teacher: _teacher.text.trim().isEmpty ? null : _teacher.text.trim(),
        meeting: CourseMeeting(weekday: _weekday, periodFrom: _from, periodTo: _to, location: _location.text.trim()),
      );
      final id = widget.existing?.id;
      await (id == null
          ? repo.add(edited)
          : delete
          ? repo.delete(id)
          : repo.edit(id, edited));
      container.invalidate(personalTimetableProvider);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (widget.existing != null && e is AppError && e.status == 404) {
        // Deleted meanwhile, by an AI tool or on another device: the timetable shows it.
        container.invalidate(personalTimetableProvider);
        toast.show(l10n.ttPersonalGone);
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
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
      titleAction: widget.existing == null
          ? null
          : UIconButton(
              key: const ValueKey('personal-delete'),
              tooltip: l10n.ttPersonalDelete,
              icon: AppIcons.trash2,
              color: Theme.of(context).colorScheme.error,
              onPressed: _busy ? null : () => _save(delete: true),
            ),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: UFormColumn(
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
            UTextField(key: const ValueKey('personal-location'), controller: _location, maxLength: 50, label: l10n.ttPersonalLocation),
            UTextField(key: const ValueKey('personal-teacher'), controller: _teacher, maxLength: 50, label: l10n.ttPersonalTeacher),
            if (personalEntryError(l10n, _error) case final why?)
              Semantics(liveRegion: true, child: UFormError(why, key: const ValueKey('personal-refused')))
            else if (ErrorBanner.shows(_error))
              ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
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
