import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/network/retry_policy.dart' show isTransient;
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/fill_scrollable.dart';
import '../../shared/widgets/saved_copy.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_change_pages.dart';
import '../ai_changes/ai_changes_notice.dart';
import '../ai_changes/ai_changes_repository.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../courses/meetings_editor.dart' show meetingLabel;
import '../courses/shown_courses.dart';
import '../periods/period_models.dart';
import 'block_title.dart';
import 'course_colors.dart';
import 'friends.dart';
import 'own_week.dart';
import 'personal_timetable.dart';
import 'shown_timetable.dart';
import 'timetable_history.dart';
import 'timetable_terms.dart';

/// One meeting of one course.
class TimetableEntry {
  const TimetableEntry(this.course, this.meeting, {this.personal, this.readOnly = false, this.inCourse, this.afterMidnight = false});

  /// A course's meeting [m] on the device's clock.
  static List<TimetableEntry> own(CourseSummary c, CourseMeeting m, int nowMs) => [
    for (final o in ownMeetings(m, c.region, nowMs))
      TimetableEntry(c, o.meeting, inCourse: o.moved ? m : null, afterMidnight: o.afterMidnight),
  ];

  /// A class the user added by hand, shown like a course meeting (its "course" is synthesized: the title, the
  /// teacher as owner). A tap edits it instead of opening a course.
  factory TimetableEntry.personal(PersonalEntry p, {bool readOnly = false}) => TimetableEntry(
    CourseSummary(id: 'personal:${p.id}', title: p.title, role: CourseRole.student, ownerName: p.teacher, meetings: [p.meeting]),
    p.meeting,
    personal: p,
    readOnly: readOnly,
  );

  final CourseSummary course;

  /// On the device's clock.
  final CourseMeeting meeting;
  final PersonalEntry? personal;

  /// The same class on the course's clock, where that is another one.
  final CourseMeeting? inCourse;

  /// The rest of a class that began the evening before.
  final bool afterMidnight;

  /// Details only, never opens or edits anything: a friend's entry, and a hand-added class out of the copy, whose form would
  /// write what it was back over what it is by now.
  final bool readOnly;

  /// Whether its course runs at [now] (the device's clock): the current term also has ones that begin later in it.
  bool runsAt(DateTime now) => course.onTimetable(CourseZone.of(course.region).epoch(now));

  /// The days of a course with dates of its own, null for one of a term.
  String? dates(AppLocalizations l10n) => course.dateMode == CourseDateMode.term ? null : course.dates.text(l10n);

  String get key =>
      '${course.id}-${meeting.id.isEmpty ? '${meeting.weekday}-${meeting.periodFrom}' : meeting.id}${afterMidnight ? '-after-midnight' : ''}';
}

/// Every meeting of [courses] and every [personal] entry, sorted by (weekday, first period, title). With [nowMs] the courses' are on
/// the device's clock in that week; without it on their own. Hand-added classes are written on the clock of who added them.
/// [saved]: [personal] is out of the copy.
List<TimetableEntry> timetableEntries(
  List<CourseSummary> courses, [
  List<PersonalEntry> personal = const [],
  int? nowMs,
  bool saved = false,
]) {
  final entries = [
    for (final c in courses)
      for (final m in c.meetings)
        if (nowMs == null) TimetableEntry(c, m) else ...TimetableEntry.own(c, m, nowMs),
    for (final p in personal) TimetableEntry.personal(p, readOnly: saved),
  ];
  // Periods of courses on other clocks say nothing about which is first.
  final byTime = entries.any((e) => e.inCourse != null);
  return entries..sort((a, b) {
    final d = a.meeting.weekday.compareTo(b.meeting.weekday);
    if (d != 0) return d;
    if (byTime) {
      final t = a.meeting.startMinute.compareTo(b.meeting.startMinute);
      if (t != 0) return t;
    }
    final s = a.meeting.periodFrom.compareTo(b.meeting.periodFrom);
    return s != 0 ? s : a.course.title.compareTo(b.course.title);
  });
}

/// Tap on a timetable entry: a course opens; a hand-added class shows its details (with an edit button), the
/// same sheet a course shows on a phone.
void openTimetableEntry(BuildContext context, TimetableEntry e) {
  if (e.personal != null) {
    unawaited(showTimetableEntryDetails(context, e));
  } else if (!e.readOnly) {
    context.go(Routes.course(e.course.id));
  }
}

/// An entry's details: name, time, room, teacher. A course offers "open course"; a hand-added class of mine
/// offers "edit"; a friend's entry offers nothing. [ownTimes]: the course keeps its own period times.
Future<void> showTimetableEntryDetails(BuildContext context, TimetableEntry entry, {bool ownTimes = false}) => showUSheet<void>(
  context: context,
  // Above the bottom navigation (the root navigator).
  builder: (sheet) {
    final l10n = AppLocalizations.of(sheet);
    final m = entry.meeting;
    final location = m.location;
    final owner = entry.course.ownerName?.trim();
    final personal = entry.personal;
    return SafeArea(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          key: ValueKey('timetable-details-${entry.key}'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(entry.course.title, style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(entry.inCourse == null ? meetingLabel(l10n, m) : _dayAndTime(l10n, m)),
            if (entry.inCourse case final theirs?)
              Text(
                l10n.zoneCourseTime(l10n.zoneTimeIn(meetingLabel(l10n, theirs), CourseZone.of(entry.course.region).city(l10n))),
                key: const ValueKey('timetable-details-course-time'),
              ),
            if (entry.dates(l10n) case final dates?) Text(dates, key: const ValueKey('timetable-details-dates')),
            if (location != null && location.isNotEmpty) Text(location),
            if (owner != null && owner.isNotEmpty)
              Text('${l10n.timetableInstructor} $owner', key: const ValueKey('timetable-details-instructor')),
            if (ownTimes)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.timetableCourseOwnTimes,
                  key: const ValueKey('timetable-own-times'),
                  style: Theme.of(sheet).textTheme.bodyMedium,
                ),
              ),
            const SizedBox(height: 16),
            if (!entry.readOnly)
              personal != null
                  ? UButton(
                      key: const ValueKey('timetable-edit-entry'),
                      icon: AppIcons.pencil,
                      onPressed: () {
                        Navigator.of(sheet).pop();
                        unawaited(showPersonalEntryEditor(context, existing: personal));
                      },
                      label: Text(l10n.ttPersonalEdit),
                    )
                  : UButton(
                      key: const ValueKey('timetable-open-course'),
                      onPressed: () {
                        Navigator.of(sheet).pop();
                        context.go(Routes.course(entry.course.id));
                      },
                      label: Text(l10n.timetableOpenCourse),
                    ),
          ],
        ),
      ),
    );
  },
);

String _dayAndTime(AppLocalizations l10n, CourseMeeting m) =>
    '${l10n.weekdayFull(weekdayLabel(l10n, m.weekday))} ${m.startTime}–${m.endTime}';

/// Days the week grid and the day list show: Monday–Friday, plus the weekend when anything meets then.
List<int> timetableDays(List<TimetableEntry> entries) {
  final weekend = entries.any((e) => e.meeting.weekday == 6 || e.meeting.weekday == 0);
  return weekend ? weekdayOrder : weekdayOrder.take(5).toList();
}

/// The day the day list shows: the [picked] one, else [today]; Monday where that is a weekend with nothing on it.
int timetableShownDay(List<TimetableEntry> entries, {required int? picked, required int today}) {
  final days = timetableDays(entries);
  return [?picked, today].where(days.contains).firstOrNull ?? days.first;
}

/// `/timetable` (SDD §22.10): the week built from GET /courses meetings (no endpoint of its own). The vertical
/// axis is continuous time marked at full hours; a meeting is placed by [meetingSpan] (its periods in the viewer's
/// table). Every size opens on the whole week (days as columns, the current time drawn on today); compact can
/// switch to a day list. The page's title is the term shown and switches it (SDD §22.75, [TimetableTerms]): the current one unless
/// another is picked, which lasts as long as the page.
class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({super.key});

  @override
  ConsumerState<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends ConsumerState<TimetablePage> {
  /// Day picked on compact; null = today.
  int? _day;

  /// Compact only: the day list instead of the week (the week is the default everywhere).
  bool _dayView = false;

  /// Whose week is shown: null = mine, else a friend's user id (read-only).
  String? _friend;
  Timer? _minute;

  /// The term picked: null = the current one, [_earlier] = the newest past one, else a [TimetableTerm.key].
  String? _term;
  static const _earlier = 'earlier';

  /// The archived courses once a past term was picked, so the switcher keeps offering their terms.
  List<CourseSummary>? _archived;
  String? _userId;

  @override
  void initState() {
    super.initState();
    // Moves the current-period / today's highlight.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shown = ref.watch(shownTimetableCoursesProvider);
    final courses = shown.value;
    // Hand-added classes; their failure never hides the courses.
    final shownAdded = ref.watch(shownTimetableProvider);
    final added = shownAdded.value;
    final personal = added.value?.entries ?? const <PersonalEntry>[];
    // Nothing to put back, or not known to be: no way into an empty history.
    final hasHistory = !added.hasError && (added.value?.hasHistory ?? false);
    final nowMs = ref.watch(clockProvider)().millisecondsSinceEpoch;
    final now = deviceTime(nowMs);
    final me = ref.watch(authStateProvider);
    final userId = me is SignedIn ? me.userId : null;
    if (userId != _userId) {
      _userId = userId;
      _term = null;
      _archived = null;
    }
    final calendars = ref.watch(appConfigProvider).terms;
    TimetableTerms termsNow() =>
        TimetableTerms.of(courses.value ?? const [], nowMs: nowMs, calendars: calendars, archived: _archived ?? const []);
    var terms = termsNow();
    // The next term that was picked may have begun since: it is the current one now.
    if (_term == terms.current.key) _term = null;
    final inPast = _term != null && _term != terms.next?.key;
    // Archived courses are asked for only here, once a past term is picked.
    final archived = inPast ? ref.watch(archivedCoursesProvider) : null;
    if (archived != null && archived.hasValue && !identical(archived.value, _archived)) {
      _archived = archived.value;
      terms = termsNow();
    }
    // Null while the past terms are not known yet, or when there are none.
    final term = _term == null
        ? terms.current
        : !inPast
        ? terms.next!
        : terms.past.where((t) => t.key == _term).firstOrNull ?? (_archived == null ? null : terms.past.firstOrNull);
    final live = term?.isCurrent ?? false;
    final own = live ? personal : const <PersonalEntry>[];
    List<CourseSummary> onWeek(List<CourseSummary> list) => [
      for (final c in list)
        if (term?.shows(c, nowMs) ?? false) c,
    ];
    final staffish = (me is SignedIn && me.canCreateCourses) || (courses.value?.any((c) => c.role.isStaff) ?? false);
    final compact = !WindowSize.of(context).showsTwoPanes;
    // At a large text scale the week's narrow columns cannot hold a title: the day list (full-width rows) takes over.
    final bigText = MediaQuery.textScalerOf(context).scale(14) / 14 >= 1.5;
    final dayView = compact && (_dayView || bigText);
    // A class added from the day list starts on the day it shows.
    final shownDay = dayView
        ? timetableShownDay(timetableEntries(onWeek(courses.value ?? const []), own, nowMs), picked: _day, today: backendWeekday(now))
        : null;
    final periods = me is SignedIn ? me.periods : PeriodTable.builtin;
    final friend = _friend == null ? null : ref.watch(friendsProvider).value?.friends.where((f) => f.userId == _friend).firstOrNull;
    bool nothing(List<CourseSummary> list) => own.isEmpty && onWeek(list).every((c) => c.meetings.isEmpty);
    final addedToCome = live && added.isLoading && !added.hasValue && !added.hasError;
    final unknownAdded = live && added.hasError && !added.hasValue && (shown.savedAt != null || isTransient(added.error!));
    final shownCourses = archived != null
        ? archived.whenData((a) => mergeArchived(courses.value ?? const [], a))
        // "No class times yet" is for the server to say, while it can still answer.
        : shown.savedAt != null && (!shown.offline || addedToCome) && nothing(courses.requireValue)
        ? const AsyncLoading<List<CourseSummary>>()
        // Nor is it known while the hand-added ones cannot be had for now.
        : unknownAdded && courses.hasValue && nothing(courses.requireValue)
        ? AsyncError<List<CourseSummary>>(added.error!, added.stackTrace ?? StackTrace.empty)
        : courses;
    // The older one, where both are out of the copy.
    final savedAt = [
      if (shown.offline) ?shown.savedAt,
      if (live && shownAdded.offline) ?shownAdded.savedAt,
    ].fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    // The empty view has the same two buttons.
    final empty = shownCourses.hasValue && nothing(shownCourses.requireValue);
    return UPage(
      documentTitle: l10n.timetableTitle,
      // The term is picked here: it keeps its place at the left while the week scrolls.
      foldTitle: false,
      // A friend's week is always the current one. Before the courses are here their calendar is not known.
      title: _friend == null && (courses.hasValue || courses.hasError)
          ? _TermTitle(
              terms: terms,
              selected: term,
              // Until the archive is read (or when it has nothing) the past is one entry.
              earlier: _archived == null || terms.past.isEmpty,
              onSelect: (key) => setState(() => _term = key),
            )
          : Text(l10n.timetableTitle),
      actions: [
        if (compact && !bigText)
          UIconButton(
            key: const ValueKey('timetable-toggle-view'),
            tooltip: _dayView ? l10n.timetableShowWeek : l10n.timetableShowDay,
            icon: _dayView ? AppIcons.calendarDays : AppIcons.rows2,
            onPressed: () => setState(() => _dayView = !_dayView),
          ),
        // Hand-added classes have no term: they are part of the current week only.
        if (_friend == null && live && !empty)
          compact
              // Phone: icon only, so the title keeps its room.
              ? UIconButton(
                  key: const ValueKey('timetable-add-personal'),
                  tooltip: l10n.ttPersonalAdd,
                  onPressed: () => showPersonalEntryEditor(context, weekday: shownDay),
                  icon: AppIcons.plus,
                )
              : UButton.quiet(
                  key: const ValueKey('timetable-add-personal'),
                  onPressed: () => showPersonalEntryEditor(context, weekday: shownDay),
                  icon: AppIcons.plus,
                  label: Text(l10n.ttPersonalAdd),
                ),
        if (_friend == null && live && !empty && hasHistory)
          UIconButton(
            key: const ValueKey('timetable-history-open'),
            tooltip: l10n.ttHistoryTitle,
            onPressed: () => showTimetableHistory(context),
            icon: AppIcons.history,
          ),
        if (friend != null) FriendMenu(friend: friend),
      ],
      body: AiChangesNotice(
        courseId: null,
        pages: {if (_friend == null) AiChangePage.timetable},
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FriendsBar(selected: _friend, onSelect: (id) => setState(() => _friend = id)),
            if (_friend == null && shownCourses.hasValue && savedAt != null) SavedCopyNote(savedAt),
            Expanded(
              child: _friend != null
                  ? _FriendWeek(
                      key: ValueKey('friend-week-$_friend'),
                      userId: _friend!,
                      now: now,
                      compact: compact,
                      dayView: dayView,
                      day: _day,
                      onDay: (d) => setState(() => _day = d),
                    )
                  : URefresh(
                      onRefresh: () async {
                        unawaited(ref.read(aiChangesProvider(null).notifier).refresh());
                        try {
                          ref.invalidate(personalTimetableProvider);
                          if (inPast) ref.invalidate(archivedCoursesProvider);
                          final done = ref.refresh(coursesProvider.future);
                          await done;
                        } on Object {
                          // The error view shows it.
                        }
                      },
                      child: AsyncView<List<CourseSummary>>(
                        value: shownCourses,
                        loading: const SkeletonList(),
                        onRetry: () {
                          ref.invalidate(archived == null ? coursesProvider : archivedCoursesProvider);
                          if (added.hasError) ref.invalidate(personalTimetableProvider);
                        },
                        describeError: ErrorCodeMapper.describe,
                        isEmpty: nothing,
                        // D22: one's own timetable can always gain a hand-added class from the empty state;
                        // students also get the next step for course times.
                        empty: live
                            ? EmptyView(
                                key: const ValueKey('timetable-empty'),
                                icon: AppIcons.calendarDays,
                                message: staffish ? l10n.timetableEmptyStaff : l10n.timetableEmptyStudent,
                                hint: staffish ? null : l10n.emptyTimetableStudentHint,
                                action: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    UButton(
                                      key: const ValueKey('timetable-empty-add'),
                                      onPressed: () => showPersonalEntryEditor(context),
                                      icon: AppIcons.plus,
                                      label: Text(l10n.ttPersonalAdd),
                                    ),
                                    if (hasHistory)
                                      UButton.secondary(
                                        key: const ValueKey('timetable-empty-history'),
                                        onPressed: () => showTimetableHistory(context),
                                        icon: AppIcons.history,
                                        label: Text(l10n.ttHistoryTitle),
                                      ),
                                  ],
                                ),
                              )
                            : EmptyView(
                                key: const ValueKey('timetable-term-empty'),
                                icon: AppIcons.calendarDays,
                                message: term == null ? l10n.timetableEarlierEmpty : l10n.timetableTermEmpty,
                              ),
                        data: (list) {
                          final entries = timetableEntries(onWeek(list), own, nowMs, shownAdded.savedAt != null);
                          if (!dayView) {
                            return _WeekGrid(
                              // Another term opens at its own first class.
                              key: ValueKey('timetable-term-${live ? '' : term?.key}'),
                              entries: entries,
                              periods: periods,
                              now: now,
                              live: live,
                              compact: compact,
                            );
                          }
                          return _DayList(entries: entries, picked: _day, now: now, live: live, onDay: (d) => setState(() => _day = d));
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page's title: the term shown, which opens the list of terms. Smaller than a page title, so a term's name fits
/// beside the actions on a phone.
class _TermTitle extends StatelessWidget {
  const _TermTitle({required this.terms, required this.selected, required this.earlier, required this.onSelect});
  final TimetableTerms terms;

  /// null = past terms that are not known yet.
  final TimetableTerm? selected;
  final bool earlier;

  /// A [TimetableTerm.key]; null = the current term.
  final ValueChanged<String?> onSelect;

  static const _currentValue = 'current';

  /// On the current term, the next one is near and has a class already: a dot says there is something in the list.
  bool get _tellsNext => (selected?.isCurrent ?? false) && terms.nextIsNear && terms.nextHasCourse;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final next = terms.next;
    final viewingNext = selected?.kind == TimetableTermKind.next;
    final value = switch (selected) {
      null => _TimetablePageState._earlier,
      final t when t.isCurrent => _currentValue,
      final t => t.key,
    };
    final options = [
      if (next != null && (terms.offersNext || viewingNext)) (next.key, next.label(l10n)),
      (_currentValue, terms.current.label(l10n)),
      for (final t in terms.past) (t.key, t.label(l10n)),
      if (earlier) (_TimetablePageState._earlier, l10n.timetableEarlierTerms),
    ];
    final label = selected?.label(l10n) ?? l10n.timetableEarlierTerms;
    final news = _tellsNext ? l10n.timetableNextNotice(next!.name.text(l10n) ?? '') : null;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      heightFactor: 1,
      // Its own context: the list opens under the words, not under the whole width of the head.
      child: Builder(
        builder: (context) => UTappable(
          key: const ValueKey('timetable-term'),
          semanticLabel: [l10n.timetableTerm, label, ?news].join(', '),
          excludeChildSemantics: true,
          onTap: () async {
            final box = context.findRenderObject()! as RenderBox;
            final picked = await showUMenuAt<String>(
              context,
              anchor: box.localToGlobal(Offset.zero) & box.size,
              items: [for (final (v, text) in options) UMenuItem(value: v, label: text, selected: v == value)],
            );
            if (picked != null && picked.value != value) onSelect(picked.value == _currentValue ? null : picked.value);
          },
          builder: (context, _) => ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.ui.minTarget),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.barTitle.tinted(c.ink),
                  ),
                ),
                const SizedBox(width: 4),
                UBadge(
                  key: news == null ? null : const ValueKey('timetable-next-dot'),
                  dot: news != null,
                  color: c.accent,
                  child: Icon(AppIcons.chevronDown, size: AppIconSize.sm, color: c.inkSoft),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A friend's week (`GET /me/friends/{uid}/timetable`): their visible courses and own classes, read-only, laid
/// out against their own period table. A friend whose timetable is private shows a note instead (also when the
/// server refuses with `friends.errTimetableHidden`).
class _FriendWeek extends ConsumerWidget {
  const _FriendWeek({
    super.key,
    required this.userId,
    required this.now,
    required this.compact,
    required this.dayView,
    required this.day,
    required this.onDay,
  });
  final String userId;
  final DateTime now;
  final bool compact;
  final bool dayView;
  final int? day;
  final ValueChanged<int> onDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final hiddenView = FillScrollable(
      child: EmptyView(
        key: const ValueKey('friend-timetable-hidden'),
        icon: AppIcons.eyeOff,
        kind: EmptyKind.noPermission,
        message: l10n.friendsTimetableHidden,
        hint: l10n.emptyHiddenHint,
      ),
    );
    final friend = ref.watch(friendsProvider).value?.friends.where((f) => f.userId == userId).firstOrNull;
    if (friend != null && !friend.timetableVisible) return hiddenView;
    final tt = ref.watch(friendTimetableProvider(userId));
    if (isTimetableHidden(tt.error) && !tt.isLoading) return hiddenView;
    return URefresh(
      onRefresh: () => ref.refresh(friendTimetableProvider(userId).future),
      child: AsyncView<FriendTimetable>(
        value: tt,
        loading: const SkeletonList(),
        onRetry: () => ref.invalidate(friendTimetableProvider(userId)),
        describeError: ErrorCodeMapper.describe,
        isEmpty: (t) => t.isEmpty,
        empty: EmptyView(key: const ValueKey('friend-timetable-empty'), icon: AppIcons.calendarDays, message: l10n.friendsTimetableEmpty),
        data: (t) {
          if (!dayView) return ReadOnlyWeek(timetable: t, now: now, compact: compact);
          return _DayList(entries: readOnlyEntries(t, now), picked: day, now: now, onDay: onDay);
        },
      ),
    );
  }
}

/// Someone else's classes as timetable entries that open nothing, in the week of [now] (the device's clock).
List<TimetableEntry> readOnlyEntries(FriendTimetable t, DateTime now) => [
  for (final e in timetableEntries(t.courses, t.entries, CourseZone.of(null).epoch(now)))
    TimetableEntry(e.course, e.meeting, personal: e.personal, readOnly: true, inCourse: e.inCourse, afterMidnight: e.afterMidnight),
];

/// A week someone shares (a friend's, a public profile's): read-only, against their own period table.
class ReadOnlyWeek extends StatelessWidget {
  const ReadOnlyWeek({super.key, required this.timetable, required this.now, this.compact = false});
  final FriendTimetable timetable;
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) =>
      _WeekGrid(entries: readOnlyEntries(timetable, now), periods: timetable.periods, now: now, compact: compact);
}

/// Minutes since midnight a meeting occupies, in the viewer's [periods]: from the start of its first period to the
/// end of its last. The single place positions and heights come from, so a course with its own times can later
/// replace it. A period the table lacks falls back to the meeting's own times, else an hourly estimate past the
/// table's last period; never throws, and the end is always after the start. A course on another clock is placed by its times.
({int startMin, int endMin}) meetingSpan(TimetableEntry e, PeriodTable periods) {
  final m = e.meeting;
  if (e.inCourse != null) return (startMin: m.startMinute, endMin: math.max(m.endMinute, m.startMinute + 1));
  final list = periods.periods;
  final from = math.max(0, m.periodFrom);
  final to = math.max(from, m.periodTo);
  final lastEnd = list.isEmpty ? 8 * 60 : list.last.endMinute;
  int estimate(int i) => lastEnd + 10 + (i - list.length) * 60;
  final start = from < list.length ? list[from].startMinute : (m.startTime.isNotEmpty ? m.startMinute : estimate(from));
  final end = to < list.length ? list[to].endMinute : (m.endTime.isNotEmpty ? m.endMinute : estimate(to) + 50);
  return (startMin: start, endMin: end > start ? end : start + 50);
}

/// Smallest and largest hour range the week shows.
const timetableMinStartHour = 8;
const timetableMinEndHour = 17;
const timetableMaxStartHour = 6;
const timetableMaxEndHour = 24;

/// Hours the week shows, `[startHour, endHour]`: earliest start rounded down and latest end rounded up to the
/// hour, never smaller than 8:00–17:00 and never beyond 6:00–24:00 (from midnight for a course on another clock).
({int startHour, int endHour}) timetableHourRange(PeriodTable periods, List<TimetableEntry> entries) {
  var start = timetableMinStartHour;
  var end = timetableMinEndHour;
  var first = timetableMaxStartHour;
  for (final e in entries) {
    final s = meetingSpan(e, periods);
    start = math.min(start, s.startMin ~/ 60);
    if (e.inCourse != null) first = math.min(first, s.startMin ~/ 60);
    end = math.max(end, (s.endMin + 59) ~/ 60);
  }
  return (startHour: math.max(first, start), endHour: math.min(timetableMaxEndHour, end));
}

/// Compact / medium: a chip per day (today preselected) and that day's meetings.
class _DayList extends StatelessWidget {
  const _DayList({required this.entries, required this.picked, required this.now, required this.onDay, this.live = true});
  final List<TimetableEntry> entries;

  /// The day that was tapped; null = none yet.
  final int? picked;
  final DateTime now;
  final ValueChanged<int> onDay;

  /// False for another term than the current one: nothing is today or in progress.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final today = live ? backendWeekday(now) : -1;
    final nowMin = minuteOfDayOf(now);
    final days = timetableDays(entries);
    final day = timetableShownDay(entries, picked: picked, today: backendWeekday(now));
    final rows = entries.where((e) => e.meeting.weekday == day).toList();
    return ListView(
      key: const ValueKey('timetable-day-list'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              for (final d in days)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: UChip(
                    key: ValueKey('timetable-day-$d'),
                    label: weekdayLabel(l10n, d),
                    selected: d == day,
                    icon: d == today && d != day ? AppIcons.calendarDays : null,
                    onSelected: (_) => onDay(d),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(l10n.weekdayFull(weekdayLabel(l10n, day)), style: theme.textTheme.titleMedium),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                l10n.timetableDayEmpty,
                key: const ValueKey('timetable-day-empty'),
                style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        for (final e in rows)
          Builder(
            builder: (context) {
              final colors = courseColors(context, e.course.id);
              final running = e.runsAt(now);
              final current = day == today && running && e.meeting.startMinute <= nowMin && nowMin < e.meeting.endMinute;
              final location = e.meeting.location;
              final ink = context.appColors;
              final inProgress = Text(
                l10n.homeInProgress,
                style: theme.textTheme.labelLarge?.copyWith(color: ink.brick, fontWeight: FontWeight.w700),
              );
              // Large text leaves no room for the words beside the title: below it then.
              final beside = MediaQuery.textScalerOf(context).scale(1) <= 1.3;
              // One day entry as a rounded object: an inset course-colour spine, start over end time,
              // the course and room; the class in progress says so in words.
              final subtitle = [
                if (location != null && location.isNotEmpty) location,
                if ((e.course.ownerName ?? '').trim().isNotEmpty) e.course.ownerName!.trim(),
                // On this term's week, but not today: when it is.
                if (live && !running) ?e.dates(l10n),
              ].join(' · ');
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: UObjectCard(
                  key: ValueKey('timetable-item-${e.key}'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                  onTap: () => openTimetableEntry(context, e),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: CourseSpine(color: colors.accent, width: 6, rounded: true),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.meeting.startTime,
                              key: ValueKey('timetable-item-start-${e.key}'),
                              style: AppTypography.numeralStyle(16, current ? ink.brick : ink.ink),
                            ),
                            Text(e.meeting.endTime, style: theme.textTheme.labelSmall?.copyWith(color: ink.muted)),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(e.course.title, style: theme.textTheme.titleMedium?.copyWith(color: ink.ink)),
                              if (subtitle.isNotEmpty) Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: ink.inkSoft)),
                              if (current && !beside) inProgress,
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Align(
                          alignment: Alignment.center,
                          child: current && beside ? inProgress : Icon(AppIcons.chevronRight, size: 16, color: ink.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Corner radius and spine width of timetable blocks (tint ground, 3px course-colour line on the left).
const _blockRadius = 3.0;
const _spineWidth = 3.0;

/// The week as a sheet of dot-grid paper: days as columns, a continuous time axis marked at full hours, a block
/// per meeting sized by its minutes. Today's column head is underlined and washed; a brick line marks the current
/// time across today's column.
class _WeekGrid extends StatefulWidget {
  const _WeekGrid({super.key, required this.entries, required this.periods, required this.now, this.live = true, this.compact = false});
  final List<TimetableEntry> entries;
  final PeriodTable periods;
  final DateTime now;

  /// False for another term than the current one: no today, now line or class in progress.
  final bool live;

  /// Phone width: narrow columns, short day names, blocks show the title and open a details sheet.
  final bool compact;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  late final ScrollController _scroll;

  /// Top padding of the scrolling area: room for the first hour label, which is centred on its line.
  static const _topPad = 8.0;

  /// Today's weekday, none (-1) when the week is not the current term's.
  int get _today => widget.live ? backendWeekday(widget.now) : -1;

  double get _hourHeight => widget.compact ? 56.0 : 64.0;

  @override
  void initState() {
    super.initState();
    // Opens an hour above the current time (today with classes, inside the range), else above the earliest meeting.
    final range = timetableHourRange(widget.periods, widget.entries);
    final nowMin = minuteOfDayOf(widget.now);
    final today = _today;
    final spans = [for (final e in widget.entries) meetingSpan(e, widget.periods)];
    final earliest = spans.isEmpty ? range.startHour * 60 : spans.map((s) => s.startMin).reduce(math.min);
    final inRange = nowMin >= range.startHour * 60 && nowMin <= range.endHour * 60;
    final anchor = (inRange && widget.entries.any((e) => e.meeting.weekday == today)) ? nowMin : earliest;
    _scroll = ScrollController(initialScrollOffset: math.max(0, (anchor - range.startHour * 60 - 60) * _hourHeight / 60));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final compact = widget.compact;
    final entries = widget.entries;
    final periods = widget.periods;
    final gutter = compact ? 30.0 : 48.0;
    final side = compact ? 8.0 : 16.0;
    final days = timetableDays(entries);
    final range = timetableHourRange(periods, entries);
    final hours = range.endHour - range.startHour;
    final today = _today;
    final nowMin = minuteOfDayOf(widget.now);
    final rangeStartMin = range.startHour * 60;
    final nowVisible = nowMin >= rangeStartMin && nowMin <= range.endHour * 60;
    return Column(
      key: const ValueKey('timetable-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 0),
          child: Row(
            children: [
              SizedBox(width: gutter),
              for (final d in days)
                Expanded(
                  child: Container(
                    key: ValueKey('timetable-head-$d'),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.only(top: 2, bottom: 6),
                    // Today: a filled ink pill — a shape, not a hue, so it never reads like a course block.
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: d == today ? c.ink : Colors.transparent, borderRadius: BorderRadius.circular(999)),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8, vertical: 2),
                        // Axis label, not content: never selectable, never I-beam.
                        child: SelectionContainer.disabled(
                          child: Text(
                            compact ? weekdayLabel(l10n, d) : l10n.weekdayFull(weekdayLabel(l10n, d)),
                            maxLines: 1,
                            softWrap: false,
                            style: AppTypography.serifStyle(compact ? 15 : 16, d == today ? c.paper : c.inkSoft),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, viewport) {
              // Few hours leave the page half empty: stretch the hours to fill the height (capped), else scroll.
              final below = 24 + MediaQuery.paddingOf(context).bottom;
              final hourHeight = math.min(math.max(_hourHeight, (viewport.maxHeight - _topPad - below) / hours), _hourHeight * 1.5);
              final minuteHeight = hourHeight / 60;
              double yOf(int minute) => (minute - rangeStartMin) * minuteHeight;
              return SingleChildScrollView(
                key: const ValueKey('timetable-week-scroll'),
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(side, _topPad, side, below),
                child: SizedBox(
                  height: hours * hourHeight,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final colWidth = (box.maxWidth - gutter) / days.length;
                      final todayIndex = days.indexOf(today);
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // No grid lines. Today's column gets a faint wash; a dot sits where each full hour meets
                          // each column's center (dot-grid paper); the hour numbers on the left give the scale.
                          if (todayIndex >= 0)
                            Positioned(
                              key: const ValueKey('timetable-today-wash'),
                              left: gutter + todayIndex * colWidth,
                              width: colWidth,
                              top: 0,
                              bottom: 0,
                              child: ColoredBox(color: c.ink.withValues(alpha: 0.035)),
                            ),
                          Positioned(
                            left: gutter,
                            right: 0,
                            top: 0,
                            bottom: 0,
                            child: CustomPaint(
                              painter: _DotGridPainter(hours: hours + 1, hourHeight: hourHeight, cols: days.length, color: c.line),
                            ),
                          ),
                          for (var h = range.startHour; h <= range.endHour; h++)
                            Positioned(
                              key: ValueKey('timetable-hour-$h'),
                              top: (h - range.startHour) * hourHeight - 8,
                              left: 0,
                              width: gutter - 10,
                              height: 16,
                              child: Align(
                                alignment: Alignment.centerRight,
                                // Axis label, not content: never selectable, never I-beam.
                                child: SelectionContainer.disabled(
                                  child: Text('$h', maxLines: 1, style: AppTypography.numeralStyle(compact ? 13 : 14, c.muted)),
                                ),
                              ),
                            ),
                          // The now line sits under the course blocks: it shows in the gaps only, never across a
                          // course.
                          if (todayIndex >= 0 && nowVisible)
                            Positioned(
                              key: const ValueKey('timetable-now-line'),
                              left: gutter + todayIndex * colWidth,
                              width: colWidth,
                              top: yOf(nowMin),
                              height: 1,
                              child: ColoredBox(color: c.brick),
                            ),
                          for (var di = 0; di < days.length; di++)
                            ..._dayBlocks(days[di], di, colWidth, gutter, minuteHeight, rangeStartMin, range.endHour * 60, today),
                          if (todayIndex >= 0 && nowVisible) ...[
                            Positioned(
                              left: gutter - 8,
                              top: yOf(nowMin) - 3,
                              width: 6,
                              height: 6,
                              child: ColoredBox(key: const ValueKey('timetable-now'), color: c.brick),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _dayBlocks(
    int day,
    int dayIndex,
    double colWidth,
    double gutter,
    double minuteHeight,
    int rangeStartMin,
    int rangeEndMin,
    int today,
  ) {
    final dayEntries = widget.entries.where((e) => e.meeting.weekday == day).toList();
    final spans = [for (final e in dayEntries) meetingSpan(e, widget.periods)];
    final lanes = _lanes(spans);
    return [
      for (var i = 0; i < dayEntries.length; i++)
        if (math.min(spans[i].endMin, rangeEndMin) > math.max(spans[i].startMin, rangeStartMin))
          Positioned(
            // 1px of paper between neighbouring cells.
            top: (math.max(spans[i].startMin, rangeStartMin) - rangeStartMin) * minuteHeight + 0.5,
            height: (math.min(spans[i].endMin, rangeEndMin) - math.max(spans[i].startMin, rangeStartMin)) * minuteHeight - 1,
            left: gutter + dayIndex * colWidth + colWidth * lanes[i].lane / lanes[i].of + 0.5,
            width: colWidth / lanes[i].of - 1,
            child: _Block(entry: dayEntries[i], viewer: widget.periods, compact: widget.compact, running: dayEntries[i].runsAt(widget.now)),
          ),
    ];
  }

  /// Side-by-side lanes for meetings whose time ranges overlap on one day (input in start order).
  static List<({int lane, int of})> _lanes(List<({int startMin, int endMin})> day) {
    final lane = List.filled(day.length, 0);
    final of = List.filled(day.length, 1);
    final order = List.generate(day.length, (i) => i)
      ..sort(
        (a, b) => day[a].startMin != day[b].startMin ? day[a].startMin.compareTo(day[b].startMin) : day[a].endMin.compareTo(day[b].endMin),
      );
    var i = 0;
    while (i < order.length) {
      // A cluster: meetings chained by overlapping times.
      var clusterEnd = day[order[i]].endMin;
      var j = i + 1;
      while (j < order.length && day[order[j]].startMin < clusterEnd) {
        clusterEnd = math.max(clusterEnd, day[order[j]].endMin);
        j++;
      }
      final laneEnds = <int>[];
      for (var k = i; k < j; k++) {
        final idx = order[k];
        final free = laneEnds.indexWhere((e) => e <= day[idx].startMin);
        if (free < 0) {
          lane[idx] = laneEnds.length;
          laneEnds.add(day[idx].endMin);
        } else {
          lane[idx] = free;
          laneEnds[free] = day[idx].endMin;
        }
      }
      for (var k = i; k < j; k++) {
        of[order[k]] = laneEnds.length;
      }
      i = j;
    }
    return [for (var k = 0; k < day.length; k++) (lane: lane[k], of: of[k])];
  }
}

/// A filled-in cell: tint ground, 3px spine, the course title on top and the room as a small square tag at the
/// bottom left.
class _Block extends StatelessWidget {
  const _Block({required this.entry, required this.viewer, this.compact = false, this.running = true});
  final TimetableEntry entry;

  /// The viewer's table: when the course's times differ, the details say the times are the course's own.
  final PeriodTable viewer;
  final bool compact;

  /// The course runs these days; false = it begins later in the term, which the spoken line says.
  final bool running;

  /// Instructor display name, null when the server sent none or it is blank.
  String? get _ownerName {
    final n = entry.course.ownerName?.trim();
    return (n == null || n.isEmpty) ? null : n;
  }

  bool get _ownTimes {
    if (entry.inCourse != null) return false; // the details say the course's time
    final m = entry.meeting;
    if (m.periodTo >= viewer.length) return true;
    return viewer.periods[m.periodFrom].startTime != m.startTime || viewer.periods[m.periodTo].endTime != m.endTime;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final hue = courseHue(entry.course.id);
    final brightness = theme.brightness;
    final location = entry.meeting.location;
    final hasRoom = location != null && location.isNotEmpty;
    // Not running these days: its dates take the instructor's line, on plain paper instead of the course's tint.
    final dates = running ? null : entry.dates(AppLocalizations.of(context));
    final owner = dates ?? _ownerName;
    final titleStyle = theme.textTheme.labelMedium?.copyWith(color: c.ink, fontWeight: FontWeight.w700, height: 1.3);
    final ground = dates == null ? courseBlockColor(hue, brightness, c.card) : c.card;
    return UTappable(
      key: ValueKey('timetable-block-${entry.key}'),
      // Phone: the block is too small for time and room, so a tap on a course shows them before opening it.
      // A hand-added class always shows its details (with edit), like a course does on a phone.
      onTap: compact && entry.personal == null
          ? () => showTimetableEntryDetails(context, entry, ownTimes: _ownTimes)
          : entry.readOnly && entry.personal == null
          ? null
          : () => openTimetableEntry(context, entry),
      builder: (context, s) => Semantics(
        // One spoken line per cell ("Course, 10:10-12:00, Room, Teacher"); the clipped texts inside are not read.
        label: [
          entry.course.title,
          if (entry.meeting.startTime.isNotEmpty) '${entry.meeting.startTime}–${entry.meeting.endTime}',
          if (hasRoom) location,
          ?_ownerName,
          ?dates,
        ].join(', '),
        excludeSemantics: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_blockRadius),
          child: ColoredBox(
            // Hover / press: the block's tint deepens a little, no ripple.
            color: s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered)
                ? Color.alphaBlend(c.ink.withValues(alpha: 0.06), ground)
                : ground,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: hue.spineOf(brightness), width: _spineWidth),
                ),
              ),
              padding: EdgeInsets.fromLTRB(compact ? 3 : 6, 3, 2, 3),
              child: LayoutBuilder(
                builder: (context, box) {
                  // Cells shorter than ~40dp keep only the title; taller ones add the instructor and the room tag.
                  final tall = box.maxHeight + 6 >= 40;
                  final showRoom = hasRoom && tall;
                  // Lines of title that fit above the room tag; short cells keep at least one.
                  final avail = box.maxHeight - (showRoom ? 21 : 0);
                  final style = titleStyle ?? const TextStyle();
                  final scaler = MediaQuery.textScalerOf(context);
                  final title = fitBlockTitle(entry.course.title, style: style, scaler: scaler, width: box.maxWidth);
                  int linesIn(double height) => math.max(1, (height / 16).floor());
                  // The instructor line (11px) is dropped when the cell is too short to keep the whole title above it: the
                  // details name the instructor, and half a title may be any course.
                  final showOwner =
                      owner != null &&
                      tall &&
                      avail >= 16 + 14 &&
                      (dates != null || title.fits(style, scaler, width: box.maxWidth, lines: linesIn(avail - 14)));
                  final lines = linesIn(avail - (showOwner ? 14 : 0));
                  return Stack(
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title.text,
                              maxLines: lines,
                              overflow: TextOverflow.ellipsis,
                              style: style.copyWith(fontSize: title.fontSize),
                            ),
                            if (showOwner)
                              Text(
                                owner,
                                key: ValueKey('timetable-owner-${entry.key}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(color: c.muted, height: 1.2),
                              ),
                          ],
                        ),
                      ),
                      if (showRoom)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Row(
                            children: [
                              Flexible(
                                child: DecoratedBox(
                                  key: ValueKey('timetable-room-${entry.key}'),
                                  decoration: BoxDecoration(
                                    color: c.paper,
                                    border: Border.all(color: c.ink, width: context.ruleWidth),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                                    child: Text(
                                      location,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall?.copyWith(color: c.ink, height: 1.2),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One small dot where every full hour meets every day column's center: the paper's texture instead of grid lines.
class _DotGridPainter extends CustomPainter {
  const _DotGridPainter({required this.hours, required this.hourHeight, required this.cols, required this.color});

  /// Hour lines to dot (range hours + 1, the closing line included).
  final int hours;
  final double hourHeight;
  final int cols;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (hours <= 0 || cols == 0) return;
    final cw = size.width / cols;
    final paint = Paint()..color = color;
    for (var r = 0; r < hours; r++) {
      for (var k = 0; k < cols; k++) {
        canvas.drawCircle(Offset((k + 0.5) * cw, r * hourHeight), 1.4, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) => old.hours != hours || old.hourHeight != hourHeight || old.cols != cols || old.color != color;
}
