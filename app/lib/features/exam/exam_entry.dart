import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/error_view.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../outbox/outbox_notices.dart';
import '../seb/exam_protection.dart';
import 'exam_fullscreen.dart';
import 'exam_monitor.dart';
import 'exam_repository.dart';

/// Where the student stands with this exam, as `GET /activities/{aid}/exam-entry` says.
enum ExamEntryState {
  /// May start now and has not: the only state the entry page shows in.
  ready,
  started,
  submitted,

  /// Not their time (not yet, or over): the paper's own page says why.
  unavailable,
  notExam;

  static ExamEntryState fromWire(Object? v) => switch (v) {
    'ready' => ready,
    'started' => started,
    'submitted' => submitted,
    'not_exam' => notExam,
    _ => unavailable,
  };
}

/// Who is signed in and which exam this is. Reading it never starts the paper.
class ExamEntry {
  const ExamEntry({
    required this.state,
    this.runNo = 1,
    this.title = '',
    this.courseTitle = '',
    this.displayName = '',
    this.studentNo,
    this.email = '',
    this.questionCount = 0,
    this.endsAt,
    this.personal = false,
    this.durationSec,
    this.latestEndAt,
    this.monitor = false,
    this.fullscreen = false,
    this.cover = false,
    this.watermark = false,
  });

  factory ExamEntry.fromJson(Map<String, dynamic> j) => ExamEntry(
    state: ExamEntryState.fromWire(j['state']),
    runNo: (j['run_no'] as num?)?.toInt() ?? 1,
    title: j['title'] as String? ?? '',
    courseTitle: j['course_title'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    email: j['email'] as String? ?? '',
    questionCount: (j['question_count'] as num?)?.toInt() ?? 0,
    endsAt: (j['ends_at'] as num?)?.toInt(),
    personal: j['timing'] == 'personal',
    durationSec: (j['duration_sec'] as num?)?.toInt(),
    latestEndAt: (j['latest_end_at'] as num?)?.toInt(),
    monitor: j['monitor'] == true,
    fullscreen: j['monitor_fullscreen'] == true,
    cover: j['cover_on_blur'] == true,
    watermark: j['watermark'] == true,
  );

  final ExamEntryState state;
  final int runNo;
  final String title;
  final String courseTitle;
  final String displayName;
  final String? studentNo;
  final String email;
  final int questionCount;

  /// The student's own deadline (ms); null = none, or ([personal]) not set before they start.
  final int? endsAt;

  /// The time counts from this student's own start (SDD §22.94); a server that does not say so has the class's.
  final bool personal;

  /// This student's length, their extension included; null = no limit.
  final int? durationSec;

  /// [personal]: when the exam ends for everyone (ms); null = when the teacher ends it.
  final int? latestEndAt;
  final bool monitor;
  final bool fullscreen;

  /// The questions are hidden while the window is not in use, and the student's number stands over the paper.
  final bool cover;
  final bool watermark;
}

/// The run a student started, as far as this device knows, so losing the network afterwards does not keep them out.
class ExamEntryStore {
  const ExamEntryStore();

  static StoreKey keyOf(String userId, String activityId) => StoreKey.user(userId, 'exam_started.$activityId');

  Future<int?> startedRun(String userId, String activityId) async =>
      int.tryParse(await const LocalStore().getString(keyOf(userId, activityId)) ?? '');

  Future<void> start(String userId, String activityId, int runNo) => const LocalStore().setString(keyOf(userId, activityId), '$runNo');
}

/// Lets the paper below ask before it reads itself again: for the server, a student's read of an open exam starts it.
class ExamEntryScope extends InheritedWidget {
  const ExamEntryScope._({required this._gate, required super.child});
  final _ExamEntryGateState _gate;

  /// Whether the paper may be read again. When not, the gate looks first: it shows the entry page, or the paper anew.
  static bool admits(BuildContext context, {int? runNo}) {
    final gate = context.getInheritedWidgetOfExactType<ExamEntryScope>()?._gate;
    if (gate == null || gate._admits(runNo)) return true;
    gate._recheck();
    return false;
  }

  /// Who is signed in, as the server last said; null when it was not asked or did not answer.
  static ExamEntry? entryOf(BuildContext context) => context.getInheritedWidgetOfExactType<ExamEntryScope>()?._gate._entry;

  @override
  bool updateShouldNotify(ExamEntryScope old) => false;
}

/// Before an exam: the student checks who they are signed in as and which exam this is, and starts it. [child] reads the
/// paper, which starts it, so it is built only once the student pressed Start, had started already, or cannot start now.
class ExamEntryGate extends ConsumerStatefulWidget {
  const ExamEntryGate({super.key, required this.courseId, required this.activityId, required this.onLeave, required this.child});
  final String courseId;
  final String activityId;

  /// "Not you?": what the page's way back does.
  final VoidCallback onLeave;
  final Widget child;

  @override
  ConsumerState<ExamEntryGate> createState() => _ExamEntryGateState();
}

enum _Show { loading, error, entry, child }

class _ExamEntryGateState extends ConsumerState<ExamEntryGate> {
  _Show _show = _Show.loading;
  ExamEntry? _entry;
  Object? _error;

  /// Started, handed in, or no exam: nothing to confirm any more in run [_run] (null = any).
  bool _opened = false;
  int? _run;

  /// The server has no such request, or shows this student nothing yet.
  bool _unknown = false;
  bool _starting = false;

  /// A fresh paper after each look that ends there.
  int _serial = 0;
  int _reads = 0;

  /// The run the live channel had open when the server was last asked: one look per opening is enough.
  int? _askedRun;
  Timer? _overTimer;

  String get _userId => switch (ref.read(authStateProvider)) {
    SignedIn(:final userId) => userId,
    _ => '',
  };

  @override
  void initState() {
    super.initState();
    final kind = ref.read(liveProvider(widget.courseId)).activities[widget.activityId]?.kind;
    if (kind != null && kind != 'exam') {
      _opened = true;
      _show = _Show.child;
    } else {
      unawaited(_read());
    }
  }

  @override
  void dispose() {
    _overTimer?.cancel();
    super.dispose();
  }

  bool _admits(int? runNo) => _unknown || (_opened && (_run == null || runNo == null || runNo == _run));

  void _recheck() {
    if (!mounted || _show == _Show.loading) return;
    setState(() => _show = _Show.loading);
    unawaited(_read());
  }

  /// The run the live channel shows open to me now, if any.
  int? _openRun() {
    final v = _viewOf(ref.read(liveProvider(widget.courseId)), widget.activityId);
    return v.synced && v.exam && v.phase == 'open' ? v.runNo : null;
  }

  /// Not to be started, says the server. It may have opened since it was asked, and the paper below would then start.
  void _notNow({bool unknown = false}) {
    final open = _openRun();
    if (open != null && open != _askedRun) {
      unawaited(_read());
    } else {
      _toChild(opened: false, unknown: unknown);
    }
  }

  void _toChild({required bool opened, int? run, bool unknown = false}) => setState(() {
    _opened = opened;
    _run = run;
    _unknown = unknown;
    _serial++;
    _show = _Show.child;
  });

  /// [quiet]: the entry page stays as it is when the look fails.
  Future<void> _read({bool quiet = false}) async {
    final read = ++_reads;
    _askedRun = _openRun();
    bool stale() => !mounted || read != _reads;
    try {
      final e = await ref.read(examRepositoryProvider).entry(widget.activityId);
      if (stale()) return;
      switch (e.state) {
        case ExamEntryState.notExam:
          _toChild(opened: true);
        case ExamEntryState.started || ExamEntryState.submitted:
          _entry = e;
          unawaited(const ExamEntryStore().start(_userId, widget.activityId, e.runNo));
          _toChild(opened: true, run: e.runNo);
        case ExamEntryState.unavailable:
          _notNow();
        case ExamEntryState.ready:
          // Pressed here, but the paper could not be read then.
          final before = await const ExamEntryStore().startedRun(_userId, widget.activityId);
          if (stale()) return;
          if (before == e.runNo) {
            _entry = e; // the paper shows who is writing
            return _toChild(opened: true, run: e.runNo);
          }
          setState(() {
            _entry = e;
            _show = _Show.entry;
          });
      }
    } on Object catch (e) {
      if (stale() || quiet) return;
      if (e is AppError && e.code == 'common.errNotFound') return _notNow(unknown: true);
      final before = await const ExamEntryStore().startedRun(_userId, widget.activityId);
      if (stale()) return;
      final live = ref.read(liveProvider(widget.courseId)).activities[widget.activityId];
      if (before != null && (live == null || live.runNo == before)) return _toChild(opened: true, run: before);
      setState(() {
        _error = e;
        _show = _Show.error;
      });
    }
  }

  Future<void> _start(ExamEntry e) async {
    if (_starting) return;
    // Inside the tap: a browser enters full screen only then.
    if (e.monitor && e.fullscreen && !ref.read(examOnlySessionProvider)) unawaited(ref.read(examBrowserProvider)?.enter());
    setState(() => _starting = true);
    final user = _userId;
    // The notice was on this page: the paper does not ask again.
    if (e.monitor) await ref.read(examMonitorStoreProvider).acknowledge(widget.activityId, user, e.runNo);
    await const ExamEntryStore().start(user, widget.activityId, e.runNo);
    if (!mounted) return;
    _starting = false;
    _reads++; // a look still under way no longer decides
    _toChild(opened: true, run: e.runNo);
  }

  void _onLive(_LiveView? prev, _LiveView next) {
    if (!next.synced) return;
    final opens = next.exam && next.phase == 'open';
    if (!opens) _askedRun = null;
    if (_show == _Show.entry) {
      // Ended, reset or my time changed: the whole class hears it at once.
      final e = _entry!;
      if (!opens || next.runNo != e.runNo || (prev?.synced ?? false)) {
        spreadFetch(() {
          if (mounted && _show == _Show.entry) unawaited(_read(quiet: true));
        });
      }
      return;
    }
    // It opened (or began a new run) while the page showed something else, or before the first snapshot.
    if (_show == _Show.child && opens && next.runNo != _askedRun) {
      final started = _opened && (_run == null || next.runNo == _run);
      if (!started) _recheck();
    }
  }

  void _over() {
    setState(() {});
    // Past the server's grace period the paper's own page says what happened. Asked again if this device's clock was ahead.
    _askWhenOver(const [3, 15, 60]);
  }

  void _askWhenOver(List<int> waits) {
    _overTimer?.cancel();
    if (waits.isEmpty) return;
    _overTimer = Timer(Duration(seconds: waits.first), () {
      if (!mounted || _show != _Show.entry) return;
      unawaited(_read(quiet: true));
      _askWhenOver(waits.sublist(1));
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<_LiveView>(liveProvider(widget.courseId).select((s) => _viewOf(s, widget.activityId)), _onLive);
    // The limits were lifted, for me or the cover for all: the notice here and what Start asks for follow. The paper reads itself.
    listenCourseChanged(
      ref,
      widget.courseId,
      'exam_limits',
      () => unawaited(_read(quiet: true)),
      active: () => mounted && _show == _Show.entry,
      onlyId: widget.activityId,
    );
    switch (_show) {
      case _Show.loading:
        return const ULoading();
      case _Show.error:
        return Column(
          children: [
            // Opened again without a connection: a hand-in still waiting is said here too.
            OutboxNotices(targetId: widget.activityId, padding: const EdgeInsets.fromLTRB(16, 12, 16, 0)),
            Expanded(
              child: ErrorView(
                key: const ValueKey('exam-entry-error'),
                subject: AppLocalizations.of(context).examPageTitle,
                error: _error!,
                describe: ErrorCodeMapper.describe,
                onRetry: _recheck,
              ),
            ),
          ],
        );
      case _Show.child:
        return ExamEntryScope._(
          gate: this,
          child: KeyedSubtree(key: ValueKey('exam-entry-child-$_serial'), child: widget.child),
        );
      case _Show.entry:
        final live = ref.watch(liveProvider(widget.courseId));
        final zone = ref.watch(courseZoneProvider(widget.courseId));
        final a = live.activities[widget.activityId];
        final e = _entry!;
        // An extension arrives over the live channel first. Where the time starts with the student there is no deadline yet:
        // the class's end is not theirs.
        final endsAt = e.personal
            ? null
            : a == null || a.runNo != e.runNo
            ? e.endsAt
            : (a.myWindowState != null ? a.myEndsAt : a.endsAt);
        return _EntryPage(
          entry: e,
          zone: zone,
          endsAt: endsAt,
          offsetMs: live.offsetMs,
          over: endsAt != null && live.serverNow() > endsAt,
          busy: _starting,
          onOver: _over,
          onStart: () => unawaited(_start(e)),
          onLeave: widget.onLeave,
        );
    }
  }
}

typedef _LiveView = ({bool synced, bool exam, String? phase, int? runNo, String? window, int? endsAt, int? durationSec, int? latestEndAt});

_LiveView _viewOf(LiveState s, String aid) {
  final a = s.activities[aid];
  return (
    synced: s.synced,
    exam: a?.isExam ?? false,
    phase: a?.phase,
    runNo: a?.runNo,
    window: a?.myWindowState,
    endsAt: a?.myEndsAt,
    durationSec: a?.durationSec,
    latestEndAt: a?.latestEndAt,
  );
}

class _EntryPage extends StatelessWidget {
  const _EntryPage({
    required this.entry,
    required this.zone,
    required this.endsAt,
    required this.offsetMs,
    required this.over,
    required this.busy,
    required this.onOver,
    required this.onStart,
    required this.onLeave,
  });

  final ExamEntry entry;
  final CourseZone zone;
  final int? endsAt;
  final int offsetMs;
  final bool over;
  final bool busy;
  final VoidCallback onOver;
  final VoidCallback onStart;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final no = entry.studentNo?.trim() ?? '';
    // The whole page scrolls, not only the column in its middle; what is shorter than the page stands in the middle of it.
    return LayoutBuilder(
      key: const ValueKey('exam-entry'),
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              constraints: const BoxConstraints(maxWidth: 552),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(entry.title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    entry.courseTitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  Text(l10n.examEntryIntro, textAlign: TextAlign.center),
                  UCard(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        _Fact(l10n.examEntryName, Text(entry.displayName, key: const ValueKey('exam-entry-name'))),
                        _Fact(l10n.examEntryStudentNo, Text(no.isEmpty ? l10n.examEntryStudentNoNone : no)),
                        _Fact(l10n.examEntryAccount, Text(entry.email)),
                        _Fact(l10n.examEntryQuestions, Text('${entry.questionCount}')),
                        if (entry.personal) ...[
                          if (entry.durationSec case final sec?)
                            _Fact(l10n.examMyDuration, Text(_length(l10n, sec), key: const ValueKey('exam-entry-length')))
                          else if (entry.latestEndAt == null)
                            _Fact(l10n.examMyDuration, Text(l10n.examEntryNoLimit)),
                          if (entry.latestEndAt case final end?)
                            _Fact(l10n.examMyLatestEnd, _deadline(context, zone, end, key: const ValueKey('exam-entry-latest'))),
                        ] else
                          _Fact(l10n.examEntryEnds, endsAt == null ? Text(l10n.examEntryNoLimit) : _deadline(context, zone, endsAt!)),
                        if (endsAt != null)
                          _Fact(
                            l10n.examTimeLeft,
                            Countdown(
                              key: ValueKey('exam-entry-cd-$endsAt'),
                              endsAt: endsAt!,
                              offsetMs: offsetMs,
                              style: theme.textTheme.titleMedium,
                              urgentWithin: const Duration(minutes: 5),
                              // No words beside it: their reserved place would push the time off the edge the other values share.
                              urgentColor: context.appColors.brick,
                              semanticsLabel: l10n.examTimeLeftSemantics,
                              onDone: onOver,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (entry.personal && entry.durationSec != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.examMyClock,
                      key: const ValueKey('exam-entry-own-clock'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ] else if (endsAt != null || entry.latestEndAt != null) ...[
                    const SizedBox(height: 8),
                    Text(l10n.examEntryClock, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                  ],
                  if (entry.latestEndAt case final end?)
                    _TimeBeforeEnd(
                      key: ValueKey('exam-entry-end-$end'),
                      endsAt: end,
                      durationSec: entry.durationSec,
                      offsetMs: offsetMs,
                      onOver: onOver,
                    ),
                  if (entry.monitor)
                    UCard(
                      key: const ValueKey('exam-entry-monitor'),
                      margin: const EdgeInsets.only(top: 16),
                      padding: const EdgeInsets.all(16),
                      child: ExamMonitorNotice(fullscreen: entry.fullscreen, cover: entry.cover, watermark: entry.watermark),
                    ),
                  const SizedBox(height: 16),
                  if (over)
                    Text(l10n.err_live_errTimeUp, key: const ValueKey('exam-entry-over'), textAlign: TextAlign.center)
                  else
                    UWidePrimary(
                      alignment: Alignment.center,
                      child: UButton(
                        key: const ValueKey('exam-entry-start'),
                        onPressed: busy ? null : onStart,
                        busy: busy,
                        icon: AppIcons.chevronRight,
                        label: Text(entry.monitor ? l10n.examMonitorGateAccept : l10n.examEntryStart),
                      ),
                    ),
                  const SizedBox(height: 8),
                  UButton.quiet(key: const ValueKey('exam-entry-leave'), onPressed: onLeave, label: Text(l10n.examEntryLeave)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _length(AppLocalizations l10n, int sec) =>
      sec % 60 == 0 ? l10n.examMyDurationMinutes(sec ~/ 60) : l10n.examMyDurationSeconds(sec ~/ 60, sec % 60);

  /// The time alone for today, else with its date; the course's own time is under it where it differs.
  static Widget _deadline(BuildContext context, CourseZone zone, int ms, {Key? key}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final note = zone.note(AppLocalizations.of(context), ms);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(zone.sameDay(ms, now) ? zone.clockSeconds(ms) : zone.dateTime(ms), key: key),
        if (note != null) Text(note, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Says it when less than the exam's length is left before it ends for everyone at [endsAt] (server ms), and when that
/// moment has come. No countdown: the student's time does not run yet.
class _TimeBeforeEnd extends StatefulWidget {
  const _TimeBeforeEnd({super.key, required this.endsAt, required this.durationSec, required this.offsetMs, required this.onOver});
  final int endsAt;
  final int? durationSec;
  final int offsetMs;
  final VoidCallback onOver;

  @override
  State<_TimeBeforeEnd> createState() => _TimeBeforeEndState();
}

class _TimeBeforeEndState extends State<_TimeBeforeEnd> {
  late final Timer _tick;
  late bool _over = _left <= 0;

  int get _left => widget.endsAt - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs);

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_over) return;
      setState(() => _over = _left <= 0);
      if (_over) widget.onOver();
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final length = widget.durationSec;
    final left = _left;
    if (length == null || left <= 0 || left >= length * 1000) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final minutes = left ~/ 60000;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        minutes < 1 ? l10n.examMyShortLast : l10n.examMyShort(minutes),
        key: const ValueKey('exam-entry-short'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.appColors.brick),
      ),
    );
  }
}

/// A label and its value on one line, the value below where both do not fit.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        children: [
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          DefaultTextStyle.merge(style: theme.textTheme.titleMedium, child: value),
        ],
      ),
    );
  }
}
