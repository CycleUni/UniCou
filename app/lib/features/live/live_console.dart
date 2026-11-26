import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_colors.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/media_image.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import '../attendance/live_banner.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import '../exam/exam_actions.dart';
import '../peer/peer_console.dart';
import 'activity_actions.dart';
import 'draws.dart';
import 'quick_key_picker.dart';
import 'vote_bars.dart';

/// Staff "live" tab: the console of the activity being played ([activityId], else the first live one),
/// or — when nothing is playing — the questions ready to play and "end class".
class LiveConsole extends ConsumerStatefulWidget {
  const LiveConsole({super.key, required this.courseId, this.activityId});
  final String courseId;
  final String? activityId;

  @override
  ConsumerState<LiveConsole> createState() => _LiveConsoleState();
}

class _LiveConsoleState extends ConsumerState<LiveConsole> {
  /// The console stays on a question after it settles, until the teacher leaves it.
  String? _last;

  String get courseId => widget.courseId;

  void _done() {
    setState(() => _last = null);
    if (widget.activityId != null) context.go('/courses/$courseId/live');
  }

  @override
  Widget build(BuildContext context) {
    final activityId = widget.activityId;
    final live = ref.watch(liveProvider(courseId));
    final playing = live.activities.values.toList()..sort((a, b) => (a.isOpen ? 0 : 1).compareTo(b.isOpen ? 0 : 1));
    final id = _last = activityId ?? (playing.isEmpty ? _last : playing.first.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(state: live),
        if (activityId == null && playing.length > 1)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (final a in playing)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('pick-${a.id}'),
                      label: Text(a.title),
                      selected: a.id == id,
                      onSelected: (_) => context.go('/courses/$courseId/live/${a.id}'),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: id == null
              ? (live.synced ? _IdlePanel(courseId: courseId) : const Center(child: CircularProgressIndicator()))
              : ActivityConsole(key: ValueKey('console-$id'), courseId: courseId, activityId: id, onDone: _done),
        ),
      ],
    );
  }
}

/// Nothing playing: ready questions with a play button, and "end class" (closes this class's
/// questions, SDD §10.3.2).
class _IdlePanel extends ConsumerStatefulWidget {
  const _IdlePanel({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_IdlePanel> createState() => _IdlePanelState();
}

class _IdlePanelState extends ConsumerState<_IdlePanel> {
  late final PagedController<Activity> _ready = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'ready', cursor: cursor),
  );
  Object? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _ready.loadMore();
  }

  @override
  void dispose() {
    _ready.dispose();
    super.dispose();
  }

  Future<void> _play(Activity a) async {
    setState(() {
      _busy = a.id;
      _error = null;
    });
    try {
      await ref.read(activitiesRepositoryProvider).open(a.id);
      if (mounted) context.go('/courses/${widget.courseId}/live/${a.id}');
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// T-QST-07: pick the kind, one tap creates and opens it (fixed A–D options or a text answer).
  Future<void> _quick() async {
    final l10n = AppLocalizations.of(context);
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(l10n.liveQuickTitle), subtitle: Text(l10n.liveQuickHint)),
            for (final t in const ['single', 'multi', 'text'])
              ListTile(
                key: ValueKey('quick-$t'),
                leading: Icon(actTypeIcon(t)),
                title: Text(t == 'text' ? actTypeLabel(l10n, t) : l10n.liveQuickChoice(actTypeLabel(l10n, t))),
                onTap: () => Navigator.of(context).pop(t),
              ),
          ],
        ),
      ),
    );
    if (type == null || !mounted) return;
    // Choice: the key now (optional, it can also be set when revealing).
    var correct = const <String>[];
    if (type != 'text') {
      final key = await showQuickKeyPicker(context, multi: type == 'multi', confirmLabel: l10n.liveQuickStart);
      if (key == null || !mounted) return;
      correct = key;
    }
    setState(() {
      _busy = 'quick';
      _error = null;
    });
    try {
      final a = await ref
          .read(activitiesRepositoryProvider)
          .quick(widget.courseId, type: type, correct: correct, idempotencyKey: const Uuid().v7());
      if (mounted) context.go('/courses/${widget.courseId}/live/${a.id}');
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Archived: read-only, no quick question or draw (409 `courses.errArchived`).
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.liveNothingPlaying,
                  key: const ValueKey('nothing-playing'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (!archived)
                IconButton(
                  key: const ValueKey('draw-open'),
                  tooltip: l10n.drawTitle,
                  onPressed: () => showDrawDialog(context, ref, widget.courseId),
                  icon: const Icon(Icons.casino_outlined),
                ),
            ],
          ),
        ),
        if (!archived)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: FilledButton.tonalIcon(
              key: const ValueKey('quick-question'),
              onPressed: _busy == null ? _quick : null,
              icon: const Icon(Icons.flash_on),
              label: Text(l10n.liveQuickTitle),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ErrorBanner(error: _error),
          ),
        // M5-F05: playing a peer review needs course groups (`fields.peer`).
        if (ErrorCodeMapper.fieldError(l10n, _error, 'peer') case final e?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              e,
              key: const ValueKey('play-peer-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(l10n.liveReadyToPlay, style: Theme.of(context).textTheme.labelLarge),
        ),
        Expanded(
          child: PagedListView<Activity>(
            controller: _ready,
            padding: EdgeInsets.zero,
            empty: EmptyView(key: const ValueKey('no-ready'), icon: Icons.quiz_outlined, message: l10n.liveNoReady),
            itemBuilder: (context, a) => ListTile(
              key: ValueKey('ready-${a.id}'),
              leading: Icon(actIcon(a)),
              title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(actKindLabel(l10n, a)),
              trailing: IconButton.filled(
                key: ValueKey('play-${a.id}'),
                tooltip: l10n.actPlay,
                onPressed: _busy == null ? () => _play(a) : null,
                icon: const Icon(Icons.play_arrow),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// T-LIVE-01～08 console for one activity: countdown, stop, extend, reveal, allow revise, names on the
/// projector, the vote chart and the answer list. Large windows show question | chart | answers.
class ActivityConsole extends ConsumerStatefulWidget {
  const ActivityConsole({super.key, required this.courseId, required this.activityId, this.onDone});
  final String courseId;
  final String activityId;

  /// Leave the console of a finished question.
  final VoidCallback? onDone;

  @override
  ConsumerState<ActivityConsole> createState() => _ActivityConsoleState();
}

class _ActivityConsoleState extends ConsumerState<ActivityConsole> {
  Activity? _activity;
  ActivityStats? _stats;
  List<ResponseEntry> _responses = const [];
  bool _anonymous = false;
  Object? _loadError;
  Object? _error;
  bool _busy = false;
  bool _loadingResponses = false;
  bool _responsesDirty = false;

  String get _aid => widget.activityId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _refreshAll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(liveProvider(widget.courseId).notifier).setView('console');
    });
  }

  Future<void> _refreshAll() async {
    try {
      final results = await Future.wait([_repo.get(_aid), _repo.stats(_aid)]);
      if (!mounted) return;
      setState(() {
        _activity = results[0] as Activity?;
        _stats = results[1] as ActivityStats?;
        _anonymous = _activity!.anonymous;
        _loadError = null;
      });
      await _loadResponses();
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// Coalesced: at most one request in flight, one more queued.
  Future<void> _loadResponses() async {
    if (_loadingResponses) {
      _responsesDirty = true;
      return;
    }
    _loadingResponses = true;
    try {
      do {
        _responsesDirty = false;
        final page = await _repo.responses(_aid);
        if (!mounted) return;
        setState(() {
          _responses = page.items;
          _anonymous = page.anonymous;
        });
      } while (_responsesDirty && mounted);
    } on Object {
      // Keep the last list; the next stats change retries.
    } finally {
      _loadingResponses = false;
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    final a = _activity;
    if (next == null) {
      // Settled (or gone): results now come from D1.
      if (prev != null) _refreshAll();
      return;
    }
    if (a != null) {
      setState(
        () => _activity = a.copyWith(
          status: next.phase,
          revealed: next.revealed,
          allowRevise: next.allowRevise,
          endsAt: next.endsAt,
          clearEndsAt: next.endsAt == null,
          runNo: next.runNo,
        ),
      );
    }
    if (prev?.answeredCount != next.answeredCount || (prev?.stats == null) != (next.stats == null)) _loadResponses();
    if (prev?.runNo != next.runNo || (prev == null && a != null && !a.isLive)) {
      // Replayed / reset: a new run starts empty.
      _refreshAll();
    }
  }

  Future<void> _act(Future<Map<String, dynamic>> Function() call) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await call();
      final a = _activity;
      if (!mounted || a == null) return;
      setState(
        () => _activity = a.copyWith(
          status: s['phase'] as String? ?? s['status'] as String?,
          revealed: s['revealed'] as bool?,
          allowRevise: s['allow_revise'] as bool?,
          showNames: s['show_names'] as bool?,
          endsAt: (s['ends_at'] as num?)?.toInt(),
        ),
      );
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Quick choice questions: pick the key (prefilled with the current one) and save it, revealing too when
  /// [reveal]. The marks change on the server, so the activity and results are fetched again.
  Future<void> _setKey({required bool reveal}) async {
    final l10n = AppLocalizations.of(context);
    final item = _activity?.item;
    if (item == null) return;
    final key = await showQuickKeyPicker(
      context,
      multi: item.type == 'multi',
      confirmLabel: reveal ? l10n.liveRevealConfirm : l10n.save,
      initial: [
        for (final o in item.options)
          if (o.isCorrect == true) o.label,
      ],
      offerSkip: false,
    );
    if (key == null || !mounted) return;
    await _act(() => _repo.patchLive(_aid, correct: key, revealed: reveal ? true : null));
    if (mounted && _error == null) await _refreshAll();
  }

  Future<void> _reset() async {
    final reset = await confirmResetActivity(context, ref, _aid);
    if (reset == null || !mounted) return;
    setState(() {
      _activity = reset;
      _stats = null;
      _responses = const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    final a = _activity;
    if (a == null) {
      return _loadError == null
          ? const Center(child: CircularProgressIndicator())
          : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _refreshAll);
    }
    // M5-F05: a peer review has its own console (presenting groups, reviewers, ranking).
    if (a.isPeer) return PeerConsole(courseId: widget.courseId, activity: a, onDone: widget.onDone);
    final liveAct = liveState.activities[_aid];
    final phase = liveAct?.phase ?? a.status;
    final stats = liveAct?.stats != null ? ActivityStats.fromJson(liveAct!.stats!) : _stats;
    final item = a.item;
    final open = phase == 'open';
    final settling = settlingStatuses.contains(phase);
    final anyChoice = a.items.any((i) => i.isChoice);
    final quickChoice = a.isQuick && (item?.isChoice ?? false);
    final timed = (liveAct?.endsAt ?? a.endsAt) != null;

    final header = _Header(
      activity: liveAct?.endsAt == null ? a : a.copyWith(endsAt: liveAct!.endsAt),
      phase: phase,
      offsetMs: liveState.offsetMs,
      answered: stats?.answeredCount ?? liveAct?.answeredCount ?? 0,
      roster: stats?.rosterCount,
      group: a.isGroup,
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (open) ...[
          FilledButton.icon(
            key: const ValueKey('live-stop'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: _busy ? null : () => _act(() => _repo.close(_aid)),
            icon: const Icon(Icons.stop),
            label: Text(l10n.liveStop),
          ),
          // Extending only makes sense with a countdown: on an untimed question it would start one instead.
          if (timed) ...[
            OutlinedButton(
              key: const ValueKey('live-extend-30'),
              onPressed: _busy ? null : () => _act(() => _repo.patchLive(_aid, extendSec: 30)),
              child: Text(l10n.liveExtend(30)),
            ),
            OutlinedButton(
              key: const ValueKey('live-extend-60'),
              onPressed: _busy ? null : () => _act(() => _repo.patchLive(_aid, extendSec: 60)),
              child: Text(l10n.liveExtend(60)),
            ),
          ],
        ],
        if (phase == 'closed' || phase == 'ready')
          FilledButton.icon(
            key: const ValueKey('live-reopen'),
            onPressed: _busy
                ? null
                : () => _act(() async {
                    final r = await _repo.open(_aid);
                    return {...r, 'status': r['phase']};
                  }),
            icon: Icon(phase == 'ready' ? Icons.play_arrow : Icons.replay),
            label: Text(phase == 'ready' ? l10n.actPlay : l10n.actReplay),
          ),
        if (phase == 'closed') ...[
          OutlinedButton.icon(
            key: const ValueKey('live-review'),
            onPressed: () => context.push('/courses/${widget.courseId}/activities/$_aid/review'),
            icon: const Icon(Icons.insights_outlined),
            label: Text(l10n.liveReview),
          ),
          OutlinedButton.icon(
            key: const ValueKey('live-export'),
            onPressed: () => showActivityExport(context, courseId: widget.courseId, activityId: _aid),
            icon: const Icon(Icons.file_download_outlined),
            label: Text(l10n.liveExport),
          ),
          OutlinedButton.icon(
            key: const ValueKey('live-reset'),
            onPressed: _busy ? null : _reset,
            icon: const Icon(Icons.restart_alt),
            label: Text(l10n.liveReset),
          ),
        ],
        if (phase == 'closed' && widget.onDone != null)
          TextButton.icon(
            key: const ValueKey('console-done'),
            onPressed: widget.onDone,
            icon: const Icon(Icons.done),
            label: Text(l10n.liveDone),
          ),
        if (settling) Text(l10n.actStatusSettling, key: const ValueKey('live-settling')),
        OutlinedButton.icon(
          key: const ValueKey('live-draw'),
          onPressed: () => showDrawDialog(
            context,
            ref,
            widget.courseId,
            activityId: _aid,
            options: a.anonymous
                ? const []
                : [
                    for (final i in a.items)
                      if (i.isChoice) ...i.options,
                  ],
          ),
          icon: const Icon(Icons.casino_outlined),
          label: Text(l10n.drawTitle),
        ),
        OutlinedButton.icon(
          key: const ValueKey('live-projector'),
          onPressed: () => context.push('/courses/${widget.courseId}/live/$_aid/projector'),
          icon: const Icon(Icons.present_to_all),
          label: Text(l10n.liveProjector),
        ),
      ],
    );
    // The on/off settings in their own row, apart from the one-off actions above.
    final toggles = <Widget>[
      // Exams: revealing also publishes scores and explanations (S-EXAM-02).
      if (anyChoice || a.isExam)
        FilterChip(
          key: const ValueKey('live-reveal'),
          label: Text(l10n.liveReveal),
          selected: a.revealed,
          onSelected: _busy || settling
              ? null
              // A quick question asks for its key only when it has none yet; otherwise this is a plain on/off
              // (the key is changed with "修改正解").
              : (v) =>
                    v && quickChoice && !(item?.hasKey ?? false) ? _setKey(reveal: true) : _act(() => _repo.patchLive(_aid, revealed: v)),
        ),
      // A quick question's key can be set or changed at any time (the answers are re-marked).
      if (quickChoice && a.revealed)
        TextButton.icon(
          key: const ValueKey('live-change-key'),
          onPressed: _busy || settling ? null : () => _setKey(reveal: false),
          icon: const Icon(Icons.edit_outlined),
          label: Text(l10n.liveChangeKey),
        ),
      if (open)
        FilterChip(
          key: const ValueKey('live-allow-revise'),
          label: Text(l10n.actAllowRevise),
          selected: a.allowRevise,
          onSelected: _busy ? null : (v) => _act(() => _repo.patchLive(_aid, allowRevise: v)),
        ),
      if (!a.anonymous)
        FilterChip(
          key: const ValueKey('live-show-names'),
          label: Text(l10n.liveShowNames),
          selected: a.showNames,
          onSelected: _busy || settling ? null : (v) => _act(() => _repo.patchLive(_aid, showNames: v)),
        ),
    ];
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        actions,
        if (toggles.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            key: const ValueKey('live-toggles'),
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: toggles,
          ),
        ],
      ],
    );
    final items = a.isMultiItem ? a.items : [?item];
    final question = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 24),
            child: _QuestionPanel(key: ValueKey('question-$i'), item: items[i], index: a.isMultiItem ? i : null, showKey: true),
          ),
      ],
    );
    final chart = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 24),
            child: _ChartPanel(
              key: ValueKey('chart-$i'),
              item: items[i],
              index: a.isMultiItem ? i : null,
              stats: stats?.item(items[i].id),
              showCorrect: true,
            ),
          ),
      ],
    );
    final answers = _ResponsesPanel(items: items, responses: _responses, anonymous: _anonymous, group: a.isGroup);
    final answersInline = _ResponsesPanel(items: items, responses: _responses, anonymous: _anonymous, group: a.isGroup, inline: true);

    final size = WindowSize.of(context);
    final top = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 8),
          controls,
          if (a.isExam)
            ExamConsoleBar(
              courseId: widget.courseId,
              activityId: _aid,
              phase: phase,
              submittedCount: liveAct?.submittedCount,
              rosterCount: stats?.rosterCount,
            ),
          ErrorBanner(error: _error),
        ],
      ),
    );
    if (size == WindowSize.large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          const Divider(height: 1),
          Expanded(
            child: Row(
              key: const ValueKey('console-three-columns'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: question),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: chart),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: answers),
              ],
            ),
          ),
        ],
      );
    }
    if (size.showsTwoPanes) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [question, const SizedBox(height: 24), chart]),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: answers),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        top,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [question, const SizedBox(height: 16), chart]),
        ),
        const Divider(height: 32),
        answersInline,
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.activity,
    required this.phase,
    required this.offsetMs,
    required this.answered,
    this.roster,
    this.group = false,
  });
  final Activity activity;
  final String phase;
  final int offsetMs;
  final int answered;
  final int? roster;

  /// Counts groups (T-QST-09).
  final bool group;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final endsAt = activity.endsAt;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(activity.title, style: theme.textTheme.titleLarge),
        PaperTag(
          actStatusLabel(l10n, phase),
          key: const ValueKey('live-phase'),
          variant: phase == 'open' ? PaperTagVariant.brick : PaperTagVariant.normal,
        ),
        if (activity.anonymous) PaperTag(l10n.actAnonymousShort),
        if (activity.isSet || activity.isQuick || activity.isGroup || activity.isExam)
          PaperTag(actKindLabel(l10n, activity), key: const ValueKey('live-kind')),
        if (phase == 'open')
          endsAt == null
              ? Text(l10n.actNoLimit, key: const ValueKey('no-limit'))
              : Countdown(key: ValueKey('cd-$endsAt'), endsAt: endsAt, offsetMs: offsetMs, style: theme.textTheme.headlineMedium),
        Text(
          group
              ? (roster == null ? l10n.liveAnsweredGroups(answered) : l10n.liveAnsweredGroupsOf(answered, roster!))
              : (roster == null ? l10n.liveAnsweredCount(answered) : l10n.liveAnsweredOf(answered, roster!)),
          key: const ValueKey('answered-count'),
          style: theme.textTheme.titleMedium,
        ),
      ],
    );
  }
}

class _QuestionPanel extends StatelessWidget {
  const _QuestionPanel({super.key, required this.item, required this.showKey, this.index});
  final ActivityItem? item;
  final bool showKey;

  /// Item number in a set.
  final int? index;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final it = item;
    if (it == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [if (index != null) l10n.actItemNo(index! + 1), actTypeLabel(l10n, it.type), if (it.isImage) l10n.liveImageRequired].join(' · '),
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 4),
        Text(
          it.prompt,
          key: ValueKey(index == null || index == 0 ? 'live-prompt' : 'live-prompt-$index'),
          style: theme.textTheme.titleMedium,
        ),
        if (it.mediaFileId != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MediaImage(fileId: it.mediaFileId!),
          ),
        ],
        const SizedBox(height: 8),
        // Letter-only options (quick questions): the chart below lists them; here just the key, if any.
        if (it.options.every((o) => o.mediaFileId == null) &&
            [for (var i = 0; i < it.options.length; i++) optionText(it.options[i].label, i)].every((t) => t == null)) ...[
          if (showKey && it.hasKey)
            Row(
              key: const ValueKey('live-key-letters'),
              children: [
                Text(l10n.liveCorrectAnswer, style: theme.textTheme.labelLarge),
                const SizedBox(width: 8),
                Text(
                  [
                    for (var i = 0; i < it.options.length; i++)
                      if (it.options[i].isCorrect == true) optionLetter(i),
                  ].join(', '),
                  style: theme.textTheme.titleMedium?.copyWith(color: context.appColors.success),
                ),
              ],
            ),
        ] else
          for (var i = 0; i < it.options.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: SizedBox(width: 28, child: Text(optionLetter(i), style: Theme.of(context).textTheme.titleMedium)),
              title: it.options[i].mediaFileId == null
                  ? Text(it.options[i].label)
                  : Row(
                      children: [
                        Flexible(child: Text(it.options[i].label)),
                        const SizedBox(width: 8),
                        MediaImage(fileId: it.options[i].mediaFileId!, height: 40),
                      ],
                    ),
              trailing: showKey && it.options[i].isCorrect == true ? Icon(Icons.check, color: context.appColors.success) : null,
            ),
      ],
    );
  }
}

class _ChartPanel extends StatelessWidget {
  const _ChartPanel({super.key, required this.item, required this.stats, required this.showCorrect, this.index});
  final ActivityItem? item;
  final ItemStats? stats;
  final bool showCorrect;
  final int? index;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final it = item;
    if (it == null) return const SizedBox.shrink();
    final s = stats;
    final label = index == null ? null : Text(l10n.actItemNo(index! + 1), style: Theme.of(context).textTheme.labelLarge);
    if (!it.isChoice) {
      final count = Text(
        l10n.liveTextAnswers(s?.answeredCount ?? 0),
        key: ValueKey(index == null || index == 0 ? 'text-count' : 'text-count-$index'),
      );
      return label == null ? count : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, count]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?label,
        VoteBars(options: it.options, counts: s?.optionCounts ?? const {}, answered: s?.answeredCount ?? 0, showCorrect: showCorrect),
        if (s?.correctCount != null && s!.answeredCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.liveCorrectRate(s.correctCount!, (s.correctCount! * 100 / s.answeredCount).round()),
              key: const ValueKey('correct-rate'),
            ),
          ),
      ],
    );
  }
}

class _ResponsesPanel extends StatelessWidget {
  const _ResponsesPanel({required this.items, required this.responses, required this.anonymous, this.group = false, this.inline = false});
  final List<ActivityItem> items;
  final List<ResponseEntry> responses;
  final bool anonymous;

  /// Group activities name the group (T-QST-09).
  final bool group;

  /// Part of an outer scroll view (compact) instead of scrolling itself.
  final bool inline;

  Widget _tile(BuildContext context, ResponseEntry r) {
    final l10n = AppLocalizations.of(context);
    final index = items.indexWhere((i) => i.id == r.itemId);
    final item = index < 0 ? (items.isEmpty ? null : items.first) : items[index];
    final who = anonymous
        ? l10n.liveAnonymousRespondent
        : group
        ? [r.groupName ?? l10n.liveNoGroupName, if (r.displayName != null) r.displayName!].join(' · ')
        : (r.displayName ?? '–');
    final summary = r.answer.isImage ? (r.answer.note ?? '') : answerSummary(r.answer, item);
    final prefix = items.length > 1 && index >= 0 ? '${l10n.actItemNo(index + 1)}：' : '';
    return ListTile(
      key: ValueKey('resp-${r.id}'),
      dense: true,
      leading: switch (r.isCorrect) {
        true => Icon(Icons.check_circle, color: context.appColors.success),
        false => Icon(Icons.cancel, color: Theme.of(context).colorScheme.error),
        null => Icon(r.answer.isImage ? Icons.image_outlined : Icons.chat_bubble_outline),
      },
      title: Text(who),
      subtitle: r.answer.isImage
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (prefix.isNotEmpty) Text(prefix),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: MediaImage(key: ValueKey('resp-image-${r.id}'), fileId: r.answer.fileId!, url: r.answer.fileUrl, height: 96),
                ),
                if (summary.isNotEmpty) Text(summary),
              ],
            )
          : Text('$prefix$summary'),
      trailing: Text(clockTime(r.submittedAt)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(l10n.liveResponses(responses.length), style: Theme.of(context).textTheme.titleSmall),
    );
    final empty = Padding(
      padding: const EdgeInsets.all(24),
      child: Center(child: Text(l10n.liveNoResponses, key: const ValueKey('no-responses'))),
    );
    if (inline) {
      return Column(
        key: const ValueKey('responses'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, if (responses.isEmpty) empty, for (final r in responses) _tile(context, r)],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: responses.isEmpty
              ? empty
              : ListView.builder(
                  key: const ValueKey('responses'),
                  itemCount: responses.length,
                  itemBuilder: (context, i) => _tile(context, responses[i]),
                ),
        ),
      ],
    );
  }
}
