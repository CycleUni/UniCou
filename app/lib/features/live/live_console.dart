import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/two_panes.dart';
import '../../core/platform/keep_awake.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import '../attendance/attendance_shortcut.dart';
import '../attendance/live_banner.dart';
import '../clustering/reasons_panel.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseZoneProvider;
import '../exam/exam_actions.dart';
import '../exam/exam_models.dart';
import '../exam/exam_open.dart';
import '../exam/exam_windows.dart';
import '../learning/decision_card.dart';
import '../learning/peer_instruction_panel.dart';
import '../peer/peer_console.dart';
import '../peer/peer_models.dart';
import '../peer/peer_repository.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/numeric.dart';
import '../question_types/numeric_answer.dart';
import '../question_types/ordering_results.dart';
import '../question_types/update_needed.dart';
import 'activity_actions.dart';
import 'class_feedback.dart';
import 'draws.dart';
import 'item_nav.dart';
import 'other_texts.dart';
import 'projector_cursor.dart';
import 'projector_remote_page.dart' show RemoteEntry;
import 'qa_wall.dart';
import 'quick_key_picker.dart';
import 'vote_bars.dart';
import 'word_cloud.dart';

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

  /// The strips move between the fixed head and the scroll view with their state.
  final _strips = GlobalKey();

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
    // Only an open question takes the console by default: one that is merely settling does not
    // pull the teacher back onto a settling screen — its row in the question list carries that state,
    // and the ready list here stays operable. `_last` keeps a console the teacher is already on.
    final open = playing.where((a) => a.isOpen);
    final id = _last = activityId ?? (open.isEmpty ? _last : open.first.id);
    final attendanceOpen = live.openAttendance?.isOpen ?? false;
    final archived = ref.watch(courseArchivedProvider(courseId));
    // The strips above the console. Start-attendance and the projector remote share one
    // row (a Wrap, so narrow widths and large text wrap instead of overflowing);
    // a running attendance sheet is a full-width banner and keeps its own row above the remote.
    final stripRows = <Widget>[
      LiveBanner(courseId: widget.courseId, state: live),
      if (attendanceOpen) ...[
        AttendanceShortcut(courseId: courseId),
        RemoteEntry(courseId: courseId),
      ] else if (!archived)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AttendanceShortcut(courseId: courseId, bare: true),
              RemoteEntry(courseId: courseId, bare: true),
            ],
          ),
        ),
      FeedbackStrip(courseId: courseId),
      QaStrip(courseId: courseId),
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
                  // Cap the chip so a long activity title ellipsizes instead of pushing
                  // the rest of the row off-screen in the unbounded horizontal list.
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: UChip(
                      key: ValueKey('pick-${a.id}'),
                      label: a.title,
                      selected: a.id == id,
                      showCheck: false,
                      onSelected: (_) => context.go('/courses/$courseId/live/${a.id}'),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
    final strips = [Column(key: _strips, crossAxisAlignment: CrossAxisAlignment.stretch, children: stripRows)];
    // Two panes: the strips stay fixed above the columns, as before. One pane: everything below
    // the course shell's banners is a single scroll view, so the strips scroll away with the
    // console instead of pinning the top of the phone screen. The console stays in one place in the
    // tree, so folding or resizing the window does not start it over.
    final two = WindowSize.fitsPanesUnderHead(context);
    final header = two ? const <Widget>[] : strips;
    // The screen stays on while something runs: a teacher watches the answers come in without touching it.
    return KeepAwakeWhile(
      on: attendanceOpen || live.activities.values.any((a) => a.isOpen),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (two) ...strips,
          Expanded(
            key: const ValueKey('live-console-body'),
            child: id != null
                ? ActivityConsole(key: ValueKey('console-$id'), courseId: courseId, activityId: id, onDone: _done, scrollHeader: header)
                : live.synced
                ? _IdlePanel(courseId: courseId, scrollHeader: header)
                : two
                ? const ULoading()
                : ListView(
                    children: [
                      ...strips,
                      const SizedBox(height: 320, child: ULoading()),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Nothing playing: ready questions with a play button, and "end class" (closes this class's
/// questions, SDD §10.3.2).
class _IdlePanel extends ConsumerStatefulWidget {
  const _IdlePanel({required this.courseId, this.scrollHeader = const []});
  final String courseId;

  /// Strips above the panel that scroll with it on one-pane widths (empty on two panes, where
  /// the caller keeps them fixed above the columns).
  final List<Widget> scrollHeader;

  @override
  ConsumerState<_IdlePanel> createState() => _IdlePanelState();
}

class _IdlePanelState extends ConsumerState<_IdlePanel> {
  late final PagedController<Activity> _ready = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'ready', cursor: cursor),
  );

  /// Drafts are listed too, with a way out (D9): a draft used to be invisible here, so a teacher
  /// who saved one as a draft found nothing to play in class.
  late final PagedController<Activity> _drafts = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'draft', cursor: cursor),
  );
  Object? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _ready.loadMore();
    _drafts.loadMore();
  }

  bool? _shown;

  /// The tab stays alive behind the others: a question written on the questions tab is here when the teacher comes back.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && _shown == false) {
      _ready.refresh((a) => a.id);
      _drafts.refresh((a) => a.id);
    }
    _shown = shown;
  }

  @override
  void dispose() {
    _ready.dispose();
    _drafts.dispose();
    super.dispose();
  }

  Future<void> _play(Activity a) async {
    setState(() {
      _busy = a.id;
      _error = null;
    });
    try {
      final opened = await openActivityAsking(context, ref, a);
      if (opened != null && mounted) context.go('/courses/${widget.courseId}/live/${a.id}');
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Save a draft as ready, then play it (D9). The full copy is fetched first and only its status
  /// changes: the stored items (or peer criteria) are left out of the update, so nothing the
  /// teacher wrote is rewritten on the way. A draft the server refuses as ready (an unfinished
  /// question) answers with its validation error, shown above the list.
  Future<void> _saveAndPlay(Activity a) async {
    setState(() {
      _busy = a.id;
      _error = null;
    });
    try {
      final repo = ref.read(activitiesRepositoryProvider);
      final full = await repo.get(a.id);
      if (full.status == 'draft') {
        if (full.isPeer) {
          await ref
              .read(peerRepositoryProvider)
              .update(
                full.id,
                rev: full.rev,
                draft: PeerDraft(
                  peer: full.peer ?? const PeerSettings(),
                  title: full.title,
                  folderId: full.folderId,
                  status: 'ready',
                  anonymous: full.anonymous,
                  allowRevise: full.allowRevise,
                  durationSec: full.durationSec,
                ),
                withPeer: false,
              );
        } else {
          await repo.update(
            full.id,
            rev: full.rev,
            draft: ActivityDraft.of(full, status: 'ready'),
            items: false,
          );
        }
      }
      if (!mounted) return;
      final opened = await openActivityAsking(context, ref, full);
      if (opened != null && mounted) context.go('/courses/${widget.courseId}/live/${a.id}');
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// T-QST-07: pick the kind, one tap creates and opens it (fixed A–D options or a text answer).
  Future<void> _quick() async {
    final l10n = AppLocalizations.of(context);
    final type = await showUSheet<String>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          URow(title: Text(l10n.liveQuickTitle), subtitle: Text(l10n.liveQuickHint)),
          for (final t in const ['single', 'multi', 'text'])
            URow(
              key: ValueKey('quick-$t'),
              leading: Icon(actTypeIcon(t)),
              title: Text(t == 'text' ? actTypeLabel(l10n, t) : l10n.liveQuickChoice(actTypeLabel(l10n, t))),
              onTap: () => Navigator.of(context).pop(t),
            ),
        ],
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

    Widget readyRow(Activity a) => URow(
      key: ValueKey('ready-${a.id}'),
      leading: Icon(actIcon(a)),
      title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(actKindLabel(l10n, a)),
      trailing: UIconButton(
        key: ValueKey('play-${a.id}'),
        filled: true,
        tooltip: l10n.actPlay,
        onPressed: _busy == a.id ? null : () => _play(a),
        icon: AppIcons.play,
      ),
    );
    Widget draftRow(Activity a) => URow(
      key: ValueKey('draft-${a.id}'),
      leading: Icon(actIcon(a)),
      title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${actKindLabel(l10n, a)} · ${l10n.actStatusDraft}'),
      trailing: UButton.secondary(
        key: ValueKey('save-play-${a.id}'),
        onPressed: _busy != a.id && !archived ? () => _saveAndPlay(a) : null,
        busy: _busy == a.id,
        icon: AppIcons.play,
        label: Text(l10n.liveSaveAndPlay),
      ),
    );
    // The tail of one paged section: a retry row after a failed page, else the loading row
    // while more pages exist (reaching it pulls the next page, as PagedListView does).
    Widget tail(PagedController<Activity> c, String errorKey) {
      if (c.error != null) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: UObjectRow(
            key: ValueKey(errorKey),
            leading: const Icon(AppIcons.circleAlert),
            title: Text(ErrorCodeMapper.describe(context, c.error!)),
            trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: l10n.retry, onPressed: c.loadMore),
          ),
        );
      }
      if (c.done) return const SizedBox.shrink();
      if (!c.loading) WidgetsBinding.instance.addPostFrameCallback((_) => c.loadMore());
      return const ULoading(padding: EdgeInsets.all(16));
    }

    // One scroll view for the whole panel: the strips, the heading, the ready list and the
    // drafts all scroll together; only the course shell's banners stay fixed above it.
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 400) {
          if (_ready.error == null) _ready.loadMore();
          if (_drafts.error == null) _drafts.loadMore();
        }
        return false;
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([_ready, _drafts]),
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...widget.scrollHeader,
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
                          UButton.quiet(
                            key: const ValueKey('draw-open'),
                            onPressed: () => showDrawDialog(context, ref, widget.courseId),
                            icon: AppIcons.dices,
                            label: Text(l10n.drawTitle),
                          ),
                      ],
                    ),
                  ),
                  if (!archived)
                    ActionBar(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      // D21: the one primary action while nothing is playing; ready questions keep their row play buttons.
                      primary: UButton(
                        key: const ValueKey('quick-question'),
                        onPressed: _busy == 'quick' ? null : _quick,
                        icon: AppIcons.zap,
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
                ],
              ),
            ),
            if (_ready.isInitialLoad && _ready.error == null)
              const SliverToBoxAdapter(child: SizedBox(height: 460, child: SkeletonList(count: 5, itemHeight: 80)))
            else if (_ready.items.isEmpty && _ready.error != null)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 320,
                  child: ErrorView(error: _ready.error!, describe: ErrorCodeMapper.describe, onRetry: _ready.reload),
                ),
              )
            else if (_ready.items.isEmpty && _ready.done)
              SliverToBoxAdapter(
                child: EmptyView(key: const ValueKey('no-ready'), icon: AppIcons.fileQuestionMark, message: l10n.liveNoReady),
              )
            else ...[
              SliverList.builder(itemCount: _ready.items.length, itemBuilder: (context, i) => readyRow(_ready.items[i])),
              SliverToBoxAdapter(child: tail(_ready, 'page-error')),
            ],
            // Drafts with their way out (D9); hidden while there are none.
            if (_drafts.items.isEmpty && _drafts.error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: URow(
                    key: const ValueKey('drafts-error'),
                    leading: const Icon(AppIcons.circleAlert),
                    title: Text(ErrorCodeMapper.describe(context, _drafts.error!)),
                    trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: l10n.retry, onPressed: _drafts.reload),
                  ),
                ),
              )
            else if (_drafts.items.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(l10n.liveDraftToPlay, style: Theme.of(context).textTheme.labelLarge),
                ),
              ),
              SliverList.builder(itemCount: _drafts.items.length, itemBuilder: (context, i) => draftRow(_drafts.items[i])),
              SliverToBoxAdapter(child: tail(_drafts, 'drafts-page-error')),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

/// T-LIVE-01–08 console for one activity: countdown, stop, extend, reveal, allow revise, names on the
/// projector, the vote chart and the answer list. Large windows show question | chart | answers.
class ActivityConsole extends ConsumerStatefulWidget {
  const ActivityConsole({super.key, required this.courseId, required this.activityId, this.onDone, this.scrollHeader = const []});
  final String courseId;
  final String activityId;

  /// Leave the console of a finished question.
  final VoidCallback? onDone;

  /// Strips above the console that scroll with it on one-pane widths (empty on two panes, where
  /// the caller keeps them fixed above the columns).
  final List<Widget> scrollHeader;

  @override
  ConsumerState<ActivityConsole> createState() => _ActivityConsoleState();
}

class _ActivityConsoleState extends ConsumerState<ActivityConsole> {
  /// A window lower than this keeps to the figure: the dots would take the room of the two panes (at the usual text size).
  static const _dotsMinHeight = 400.0;

  final _questionPanel = GlobalKey();
  final _answersPanel = GlobalKey();

  Activity? _activity;
  ActivityStats? _stats;
  List<ResponseEntry> _responses = const [];
  bool _anonymous = false;
  Object? _loadError;
  Object? _error;

  /// Busy per action (`stop`, `extend`, `reveal`, …), never one lock for the whole console:
  /// one slow call must not freeze the other controls (or page turns) of this entity.
  final Set<String> _busy = {};
  late final _answers = ReloadGate(_loadResponses, steadyGap: const Duration(seconds: 10));

  /// T-QST-13: the "Other" texts per single-choice item that offers it, every page of that item.
  Map<String, List<String>> _otherTexts = const {};
  late final _others = ReloadGate(_loadOtherTexts, steadyGap: const Duration(seconds: 10));
  bool _loadingOther = false;
  bool _otherDirty = false;

  /// Sets and exams: the item shown alone, `null` = every item (SDD §22.25).
  int? _itemIndex;

  /// On this screen only: the key, who is right and how many, asked for while answering is open. Hidden otherwise until it
  /// ends or the key is published, as the screen may be mirrored to the class.
  bool _showKey = false;

  /// Signals the compact "more" sheet to rebuild when local console state changes.
  final _sheetTick = ValueNotifier<int>(0);
  BuildContext? _sheet;
  bool _sheetOpen = false;

  String get _aid => widget.activityId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  void _update(VoidCallback fn) {
    setState(fn);
    if (_sheetOpen) _sheetTick.value++;
  }

  void _closeSheet() {
    final sheet = _sheet;
    if (sheet == null) return;
    _sheet = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!sheet.mounted) return;
      final route = ModalRoute.of(sheet);
      if (route == null || !route.isActive) return;
      route.isCurrent ? Navigator.of(sheet).pop() : Navigator.of(sheet).removeRoute(route);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void initState() {
    super.initState();
    _refreshAll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(liveProvider(widget.courseId).notifier).showConsole();
    });
  }

  @override
  void didUpdateWidget(ActivityConsole oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      _showKey = false;
      _closeSheet();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Under the projector or behind another tab: the lists wait until they are seen again.
    _answers.paused = _others.paused = !TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _closeSheet();
    _sheetTick.dispose();
    _answers.dispose();
    _others.dispose();
    super.dispose();
  }

  late final _ledger = HintLedger.of(context, widget.courseId);

  /// Settled, then the key or the names were shown from elsewhere (the phone remote, a TA): only the activity itself moved, but a
  /// quick question may have got its key with it, and then every answer was marked again.
  Future<void> _refreshSettled() async {
    if (_activity?.isQuick ?? false) return _refreshAll();
    try {
      final a = await _ledger.during(() => _repo.get(_aid));
      if (mounted) _update(() => _activity = a);
    } on Object {
      // Keep what is shown; the next hint retries.
    }
  }

  Future<void> _refreshAll({bool again = false}) async {
    try {
      final results = await _ledger.during(() => Future.wait([_repo.get(_aid), _repo.stats(_aid)]));
      if (!mounted) return;
      final next = results[0] as Activity?;
      final reopened =
          next != null &&
          next.status == 'open' &&
          (_activity?.id != next.id || _activity?.status != 'open' || _activity?.runNo != next.runNo);
      _update(() {
        _activity = next;
        _stats = results[1] as ActivityStats?;
        _anonymous = _activity!.anonymous;
        _loadError = null;
        if (reopened) _showKey = false;
      });
      // Opened or reset while this was being read: read the new run.
      final live = ref.read(liveProvider(widget.courseId)).activities[_aid];
      if (!again && live != null && live.runNo > _activity!.runNo) return await _refreshAll(again: true);
      await Future.wait([_answers.now(), _others.now()]);
    } on Object catch (e) {
      if (mounted) _update(() => _loadError = e);
    }
  }

  Future<void> _loadResponses() async {
    try {
      final page = await _repo.responses(_aid);
      if (!mounted) return;
      _update(() {
        _responses = page.items;
        _anonymous = page.anonymous;
      });
    } on Object {
      // Keep the last list; the next stats change retries.
    }
  }

  /// T-QST-13: the "Other" texts of every item that offers it, item by item and page by page (the answer list
  /// above is one page across all items). At most one read in flight, one more queued;
  /// after a change, [_others] spaces them out.
  Future<void> _loadOtherTexts() async {
    if (_loadingOther) {
      _otherDirty = true;
      return;
    }
    _loadingOther = true;
    try {
      do {
        _otherDirty = false;
        final items = [
          for (final i in _activity?.items ?? const <ActivityItem>[])
            if (i.allowOther && i.id != null) i.id!,
        ];
        if (items.isEmpty) return;
        final texts = <String, List<String>>{};
        for (final id in items) {
          texts[id] = await loadOtherTexts(_repo, _aid, id);
        }
        if (!mounted) return;
        _update(() => _otherTexts = texts);
      } while (_otherDirty && mounted);
    } on Object {
      // Keep the last texts; the next "Other" count change retries.
    } finally {
      _loadingOther = false;
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    final a = _activity;
    if (next == null) {
      // Settled (or gone): results now come from D1.
      if (prev != null) _refreshAll();
      return;
    }
    final reopening = next.phase == 'open' && (prev == null || prev.phase != 'open' || prev.runNo != next.runNo);
    if (a != null || reopening) {
      _update(() {
        if (a != null) {
          _activity = a.copyWith(
            status: next.phase,
            revealed: next.revealed,
            allowRevise: next.allowRevise,
            endsAt: next.endsAt,
            clearEndsAt: next.endsAt == null,
            runNo: next.runNo,
          );
        }
        if (reopening) _showKey = false;
      });
    }
    if (prev != null && prev.phase != next.phase) {
      // Answering ended or goes on: the lists as they are now, without waiting for the gap.
      _answers.now();
      _others.now();
    } else {
      final otherMoved = otherCountsKey(prev?.stats) != otherCountsKey(next.stats);
      // A changed answer keeps the count; the new stats say that the list moved too.
      if (prev?.answeredCount != next.answeredCount || !identical(prev?.stats, next.stats) || otherMoved) {
        _answers.poke();
      }
      // A revision to or from "Other" keeps the answer count; its "Other" count still moves (the texts follow).
      if (otherMoved || (prev?.stats == null) != (next.stats == null)) _others.poke();
    }
    // The first live state of a page just opened is no change: only another run, or a question opened since it was read.
    if (prev == null ? a != null && (a.runNo != next.runNo || !a.isLive) : prev.runNo != next.runNo) {
      // Replayed / reset: a new run starts empty. A replay from here reads once it is done (see [_rerun]).
      if (!_busy.contains('rerun')) _refreshAll();
    }
  }

  Future<void> _act(Future<Map<String, dynamic>> Function() call, {String action = 'activity'}) async {
    if (_busy.contains(action)) return;
    _update(() {
      _busy.add(action);
      _error = null;
    });
    try {
      final s = await call();
      await _ledger.during(() async {}); // the hint of this write is in its answer
      final a = _activity;
      if (!mounted || a == null) return;
      final nextStatus = s['phase'] as String? ?? s['status'] as String?;
      _update(() {
        if (nextStatus == 'open' && a.status != 'open') _showKey = false;
        _activity = a.copyWith(
          status: nextStatus,
          revealed: s['revealed'] as bool?,
          allowRevise: s['allow_revise'] as bool?,
          showNames: s['show_names'] as bool?,
          endsAt: (s['ends_at'] as num?)?.toInt(),
        );
      });
    } on Object catch (e) {
      if (!mounted) return;
      // T-EXAM-14: publishing waits for every extension and make-up; say whose.
      if (_activity?.isExam == true && isWindowsPending(e)) {
        final l10n = AppLocalizations.of(context);
        await explainExamWindowError(
          context,
          ref,
          _aid,
          e,
          title: l10n.examRevealPendingTitle,
          message: _personal ? l10n.examTeachRevealRunning : l10n.examRevealPending,
          courseId: widget.courseId,
        );
      } else {
        _update(() => _error = e);
      }
    } finally {
      if (mounted) _update(() => _busy.remove(action));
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
    await _act(
      () => _repo.patchLive(_aid, correct: key, revealed: reveal ? true : null),
      action: 'reveal',
    );
    if (mounted && _error == null) await _refreshAll();
  }

  /// Ends answering. A question asks first and offers "undo" in the toast (the activity opens again, the
  /// same way "replay" does); an exam keeps its own flow (T-EXAM-14: extensions, make-ups).
  Future<void> _stop(Activity a) async {
    if (_busy.contains('stop')) return;
    if (a.isExam) {
      // Pre-check first (extension holders decide class-period vs everyone), marking after:
      // then the shared non-blocking stop and straight back to the list, like a question. If
      // only the class period ended, the settlement clears itself and the exam stays open for
      // extensions; its row in the list says so.
      _update(() => _busy.add('stop'));
      bool? force;
      try {
        final live = ref.read(liveProvider(widget.courseId));
        force = await decideExamStop(
          context,
          ref,
          _aid,
          courseId: widget.courseId,
          personal: _personal,
          // A percentage is of the length as set, not of what was added since.
          durationSec: a.durationSec,
          nowMs: live.serverNow(),
        );
      } finally {
        if (mounted) _update(() => _busy.remove('stop'));
      }
      if (force == null || !mounted) return;
      final router = GoRouter.of(context);
      final repo = _repo;
      final courseId = widget.courseId;
      final aid = _aid;
      unawaited(
        ref
            .read(liveProvider(courseId).notifier)
            .stopEntity(
              kind: 'activity',
              id: aid,
              title: a.title,
              closeCall: () => repo.close(aid, force: force!),
            ),
      );
      router.go('/courses/$courseId/activities');
      return;
    }
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.liveStopConfirmTitle,
      message: l10n.liveStopConfirmMessage,
      confirmLabel: l10n.liveStop,
      destructive: true,
    );
    if (!ok || !mounted) return;
    // Non-blocking stop: mark the row settling and send the close, then go straight back to the
    // question list — settlement finishes in the background and that row updates itself (or shows
    // settlement failed with a retry). The teacher never waits on a settling console.
    final toast = UToaster.of(context);
    final router = GoRouter.of(context);
    final repo = _repo;
    final courseId = widget.courseId;
    final aid = _aid;
    final stopped = ref.read(liveProvider(courseId).notifier).stopActivity(aid, title: a.title);
    router.go('/courses/$courseId/activities');
    unawaited(
      stopped.then((stoppedOk) {
        if (!stoppedOk) return; // The list row already shows settlement failed with the error and a retry.
        toast.show(
          l10n.liveStopDone,
          actionLabel: l10n.liveStopUndo,
          duration: const Duration(seconds: 8),
          onAction: () => unawaited(() async {
            try {
              await repo.open(aid);
              router.go('/courses/$courseId/live/$aid');
            } on Object catch (e) {
              toast.show(e is AppError ? ErrorCodeMapper.message(l10n, e.code) : l10n.errorGeneric);
            }
          }()),
        );
      }),
    );
  }

  /// P1-31 rerun same question: one press starts a new run of the same question (this one stays in the review).
  Future<void> _rerun() async {
    await _act(() async {
      await _repo.reset(_aid);
      final r = await _repo.open(_aid);
      return {...r, 'status': r['phase']};
    }, action: 'rerun');
    // Whether or not it opened, show what the server has now.
    if (mounted) await _refreshAll();
  }

  Future<void> _reset() async {
    final reset = await confirmResetActivity(context, ref, _aid, courseId: widget.courseId);
    if (reset == null || !mounted) return;
    _update(() {
      _activity = reset;
      _stats = null;
      _responses = const [];
      _otherTexts = const {};
    });
  }

  /// An exam whose time counts from each student's own start.
  bool get _personal => (_activity?.isExam ?? false) && (_activity!.exam?.isPersonal ?? false);

  List<Widget> _controls(
    AppLocalizations l10n,
    Activity a, {
    required String phase,
    required bool open,
    required bool timed,
    required bool settling,
    required bool canReveal,
    required bool quickChoice,
    required ActivityItem? item,
    required int? submitted,
    required int? roster,
    VoidCallback? closeSheet,
  }) {
    final inSheet = closeSheet != null;
    VoidCallback leaving(VoidCallback run) => () {
      closeSheet?.call();
      run();
    };
    // Sets and exams: the projector starts on the item shown here.
    final projector = '/courses/${widget.courseId}/live/$_aid/projector${a.isMultiItem && _itemIndex != null ? '?item=$_itemIndex' : ''}';
    final toggles = _toggles(l10n, a, open: open, settling: settling, canReveal: canReveal, quickChoice: quickChoice, item: item);
    final export = leaving(() => showActivityExport(context, courseId: widget.courseId, activityId: _aid));
    // What is used in class stays in view, by what it is for: answering, what the class sees, the exam's pages, the rest.
    return [
      if (settling && !inSheet)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            USpinner(size: AppIconSize.sm, semanticLabel: l10n.actStatusSettling),
            const SizedBox(width: 8),
            Text(l10n.actStatusSettling, key: const ValueKey('live-settling')),
          ],
        ),
      ActionGroup(
        key: const ValueKey('live-group-answering'),
        label: l10n.groupAnswering,
        children: [
          if (open) ...[
            if (!inSheet)
              UButton.danger(
                key: const ValueKey('live-stop'),
                // Exams: students on extra time go on unless the teacher ends it for everyone (T-EXAM-14).
                onPressed: _busy.contains('stop') ? null : () => _stop(a),
                icon: AppIcons.square,
                label: Text(l10n.liveStop),
              ),
            // Extending only makes sense with a countdown: on an untimed question it would start one instead.
            if (timed) ...[
              UButton.secondary(
                key: const ValueKey('live-extend-30'),
                onPressed: _busy.contains('extend') ? null : () => _act(() => _repo.patchLive(_aid, extendSec: 30), action: 'extend'),
                label: Text(_personal ? l10n.examTeachExtend(30) : l10n.liveExtend(30)),
              ),
              UButton.secondary(
                key: const ValueKey('live-extend-60'),
                onPressed: _busy.contains('extend') ? null : () => _act(() => _repo.patchLive(_aid, extendSec: 60), action: 'extend'),
                label: Text(_personal ? l10n.examTeachExtend(60) : l10n.liveExtend(60)),
              ),
            ],
          ],
          if ((phase == 'closed' || phase == 'ready') && (!inSheet || a.isExam && phase == 'closed'))
            UButton(
              key: const ValueKey('live-reopen'),
              // D21: a settled exam's primary action is grading (ExamConsoleBar); reopening it is the exception.
              variant: phase == 'closed' && a.isExam ? UButtonVariant.secondary : UButtonVariant.primary,
              onPressed: _busy.contains('reopen')
                  ? null
                  : leaving(
                      () => _act(() async {
                        final r = await openActivityAsking(context, ref, a);
                        // Cancelled: nothing changed.
                        return r == null ? const {} : {...r, 'status': r['phase']};
                      }, action: 'reopen'),
                    ),
              icon: phase == 'ready' ? AppIcons.play : AppIcons.rotateCcw,
              label: Text(phase == 'ready' ? l10n.actPlay : l10n.actReplay),
            ),
          if (phase == 'closed' && widget.onDone != null)
            UButton.secondary(
              key: const ValueKey('console-done'),
              onPressed: leaving(widget.onDone!),
              icon: AppIcons.check,
              label: Text(l10n.liveDone),
            ),
          ...toggles.answering,
        ],
      ),
      ActionGroup(
        key: const ValueKey('live-group-display'),
        label: l10n.groupDisplay,
        children: [
          UButton.secondary(
            key: const ValueKey('live-projector'),
            onPressed: leaving(() => context.push(projector)),
            icon: AppIcons.presentation,
            label: Text(l10n.liveProjector),
          ),
          if (ref.watch(projectorWindowAvailableProvider))
            ProjectorWindowButton(key: const ValueKey('live-projector-window'), location: projector),
          ...toggles.display,
        ],
      ),
      if (a.isExam)
        ExamConsoleBar(
          courseId: widget.courseId,
          activityId: _aid,
          phase: phase,
          submittedCount: submitted,
          rosterCount: roster,
          showGrading: !inSheet,
          showSubmittedCount: !inSheet,
          onBeforeNavigate: closeSheet,
        ),
      ActionGroup(
        key: const ValueKey('live-group-tools'),
        label: l10n.groupTools,
        children: [
          UButton.secondary(
            key: const ValueKey('live-draw'),
            onPressed: leaving(
              () => showDrawDialog(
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
                otherItems: a.anonymous
                    ? const []
                    : [
                        for (final i in a.items)
                          if (i.allowOther) i,
                      ],
              ),
            ),
            icon: AppIcons.dices,
            label: Text(l10n.drawTitle),
          ),
          if (phase == 'closed' && !a.isExam && ref.watch(appConfigProvider).orderingEnabled && a.items.any((i) => i.isOrdering))
            UButton.secondary(
              key: const ValueKey('live-rerun-order'),
              onPressed: _busy.contains('rerun') ? null : leaving(_rerun),
              icon: AppIcons.rotateCcw,
              label: Text(l10n.orderingRerun),
            ),
          if (phase == 'closed') ...[
            UButton.secondary(
              key: const ValueKey('live-review'),
              onPressed: leaving(() => context.push('/courses/${widget.courseId}/activities/$_aid/review')),
              icon: AppIcons.trendingUp,
              label: Text(l10n.liveReview),
            ),
            if (a.isExam)
              UButtonMenu<VoidCallback>(
                key: const ValueKey('live-export-menu'),
                icon: AppIcons.download,
                label: l10n.exportMenu,
                onSelected: (run) => run(),
                items: [
                  UMenuItem(key: const ValueKey('live-export'), value: export, icon: AppIcons.list, label: l10n.liveExport),
                  UMenuItem(
                    key: const ValueKey('exam-export'),
                    value: leaving(() => showExamScoresExport(context, ref, courseId: widget.courseId, activityId: _aid)),
                    icon: AppIcons.trophy,
                    label: l10n.examExportScores,
                  ),
                ],
              )
            else
              UButton.secondary(
                key: const ValueKey('live-export'),
                onPressed: export,
                icon: AppIcons.download,
                label: Text(l10n.liveExport),
              ),
            // Clearing the records is the one thing here that cannot be taken back: a tap away from the rest.
            if (!inSheet)
              MoreMenu(
                key: const ValueKey('live-more'),
                actions: [
                  PageAction(
                    key: const ValueKey('live-reset'),
                    destructive: true,
                    onPressed: _busy.contains('reset') ? null : _reset,
                    icon: AppIcons.rotateCcw,
                    label: l10n.liveReset,
                  ),
                ],
              ),
          ],
        ],
      ),
    ];
  }

  /// Primary control for the compact bottom bar: stop while open, grading for a closed exam, otherwise play / replay.
  Widget? _compactPrimary(AppLocalizations l10n, Activity a, {required String phase, required bool open}) {
    if (open) {
      return UButton.danger(
        key: const ValueKey('live-stop'),
        expand: true,
        onPressed: _busy.contains('stop') ? null : () => _stop(a),
        icon: AppIcons.square,
        label: Text(l10n.liveStop),
      );
    }
    if (phase == 'closed' && a.isExam) {
      return UButton(
        key: const ValueKey('exam-grading'),
        expand: true,
        onPressed: () => context.push('/courses/${widget.courseId}/activities/$_aid/grading'),
        icon: AppIcons.messageSquareQuote,
        label: Text(l10n.gradingTitle),
      );
    }
    if (phase == 'closed' || phase == 'ready') {
      return UButton(
        key: const ValueKey('live-reopen'),
        expand: true,
        onPressed: _busy.contains('reopen')
            ? null
            : () => _act(() async {
                final r = await openActivityAsking(context, ref, a);
                return r == null ? const {} : {...r, 'status': r['phase']};
              }, action: 'reopen'),
        icon: phase == 'ready' ? AppIcons.play : AppIcons.rotateCcw,
        label: Text(phase == 'ready' ? l10n.actPlay : l10n.actReplay),
      );
    }
    return null;
  }

  /// Pinned phone bottom bar: the primary phase control and one "more" button, above the safe area.
  Widget _compactBottomBar(
    BuildContext context,
    AppLocalizations l10n,
    Activity a, {
    required String phase,
    required bool open,
    required bool settling,
  }) {
    final c = context.appColors;
    final primary = _compactPrimary(l10n, a, phase: phase, open: open);
    return UKeepClear(
      child: DecoratedBox(
        key: const ValueKey('live-bottom-bar'),
        decoration: BoxDecoration(
          color: c.paper,
          border: Border(
            top: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: SafeArea(
          top: false,
          left: false,
          right: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                if (primary != null) ...[
                  Expanded(child: primary),
                  const SizedBox(width: 8),
                ] else if (settling) ...[
                  Expanded(
                    child: Row(
                      children: [
                        USpinner(size: AppIconSize.sm, semanticLabel: l10n.actStatusSettling),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(l10n.actStatusSettling, key: const ValueKey('live-settling'), overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else
                  const Spacer(),
                UButton.secondary(
                  key: const ValueKey('live-more'),
                  onPressed: _openMoreSheet,
                  icon: AppIcons.ellipsis,
                  label: Text(l10n.actMore),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the phone "more" sheet with every secondary control and live-updating toggle chips.
  Future<void> _openMoreSheet() async {
    if (_sheetOpen) return;
    _update(() => _sheetOpen = true);
    try {
      await showUSheet<void>(
        context: context,
        builder: (sheetCtx) {
          _sheet = sheetCtx;
          return ListenableBuilder(
            listenable: _sheetTick,
            builder: (sheetCtx, _) => Consumer(
              builder: (sheetCtx, ref, _) {
                final a = _activity;
                if (a == null) return const SizedBox.shrink();
                final l10n = AppLocalizations.of(sheetCtx);
                final liveState = ref.watch(liveProvider(widget.courseId));
                final liveAct = liveState.activities[_aid];
                final phase = liveAct?.phase ?? a.status;
                final stats = liveAct?.stats != null ? ActivityStats.fromJson(liveAct!.stats!) : _stats;
                final item = a.item;
                final open = phase == 'open';
                final settling = settlingStatuses.contains(phase);
                final canReveal = a.items.any((i) => i.canReveal);
                final quickChoice = a.isQuick && (item?.isChoice ?? false);
                final windows = a.isExam && open
                    ? ref.watch(examWindowsProvider((courseId: widget.courseId, activityId: _aid))).value
                    : null;
                final makeup = windows?.makeupOpen ?? false;
                final makeupEnds = [for (final w in windows?.makeupNow ?? const <ExamWindow>[]) ?w.makeupEndsAt];
                final endsAt = makeup ? (makeupEnds.isEmpty ? null : makeupEnds.reduce(math.max)) : (liveAct?.endsAt ?? a.endsAt);
                final personal = _personal;
                final durationSec = (liveAct?.isPersonal ?? false) ? liveAct!.durationSec : a.durationSec;
                final timed =
                    !makeup && (personal ? (durationSec != null || endsAt != null) && windows?.generalEndedAt == null : endsAt != null);

                void closeSheet() {
                  if (sheetCtx.mounted && (ModalRoute.of(sheetCtx)?.isCurrent ?? false)) Navigator.of(sheetCtx).pop();
                }

                final groups = _controls(
                  l10n,
                  a,
                  phase: phase,
                  open: open,
                  timed: timed,
                  settling: settling,
                  canReveal: canReveal,
                  quickChoice: quickChoice,
                  item: item,
                  submitted: liveAct?.submittedCount,
                  roster: stats?.rosterCount,
                  closeSheet: closeSheet,
                );
                return SingleChildScrollView(
                  key: const ValueKey('live-more-sheet'),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(l10n.actMore, style: Theme.of(sheetCtx).textTheme.titleMedium)),
                          UCloseButton(onPressed: closeSheet),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final (i, group) in groups.indexed) ...[if (i > 0) const SizedBox(height: 16), group],
                      if (open && personal && !makeup && durationSec != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          l10n.examTeachOwnTimeNote,
                          key: const ValueKey('live-own-time-note'),
                          style: Theme.of(sheetCtx).textTheme.bodyMedium,
                        ),
                      ],
                      if (open && personal && timed) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.examTeachExtendNote,
                          key: const ValueKey('live-extend-note'),
                          style: Theme.of(sheetCtx).textTheme.bodyMedium,
                        ),
                      ],
                      if (phase == 'closed') ...[
                        const SizedBox(height: 12),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: UButton(
                            key: const ValueKey('live-reset'),
                            variant: UButtonVariant.dangerQuiet,
                            onPressed: _busy.contains('reset')
                                ? null
                                : () {
                                    closeSheet();
                                    return _reset();
                                  },
                            icon: AppIcons.rotateCcw,
                            label: Text(l10n.liveReset),
                          ),
                        ),
                      ],
                      if (_error != null) ...[const SizedBox(height: 8), ErrorBanner(error: _error)],
                    ],
                  ),
                );
              },
            ),
          );
        },
      );
    } finally {
      _sheet = null;
      if (mounted) _update(() => _sheetOpen = false);
    }
  }

  /// The item to look at (null = all of them). The projector in a window of its own goes along.
  void _pickItem(int? i) {
    _update(() => _itemIndex = i);
    if (i != null && ref.read(projectorWindowProvider).isOpen) unawaited(_moveProjector());
  }

  bool _movingProjector = false;

  /// Only while a projector shows this activity: looking through another one must not change what the class sees.
  /// One at a time; steps made meanwhile end in one move to the last of them.
  Future<void> _moveProjector() async {
    if (_movingProjector) return;
    _movingProjector = true;
    try {
      final repo = ref.read(projectorRepositoryProvider);
      final aid = _aid;
      final shown = await repo.get(widget.courseId);
      if (shown.screens == 0 || shown.activityId != aid) return;
      var at = shown.item;
      while (mounted && aid == _aid && _itemIndex != null && _itemIndex != at) {
        at = _itemIndex!;
        await repo.move(widget.courseId, aid, at);
      }
    } on Object {
      // The projector keeps its item; its own buttons and keys still change it.
    } finally {
      _movingProjector = false;
    }
  }

  /// Names on the projector are seen by the whole class the moment they appear: turning them on
  /// asks first, turning them off does not (D11).
  Future<void> _setShowNames(bool on) async {
    if (on) {
      final l10n = AppLocalizations.of(context);
      final ok = await confirm(
        context,
        title: l10n.liveShowNamesConfirmTitle,
        message: l10n.liveShowNamesConfirmMessage,
        confirmLabel: l10n.liveShowNames,
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    await _act(() => _repo.patchLive(_aid, showNames: on), action: 'show-names');
  }

  /// While answering is open the class must not read the key here, unless it is published to them (an exam's never is by then).
  static bool _hidesKey(Activity a, {required bool open}) => open && (a.isExam || !a.revealed);

  ({List<Widget> answering, List<Widget> display}) _toggles(
    AppLocalizations l10n,
    Activity a, {
    required bool open,
    required bool settling,
    required bool canReveal,
    required bool quickChoice,
    required ActivityItem? item,
  }) {
    return (
      answering: [
        // An exam's hand-in is final.
        if (open && !a.isExam)
          UChip(
            key: const ValueKey('live-allow-revise'),
            label: l10n.actAllowRevise,
            selected: a.allowRevise,
            onSelected: _busy.contains('allow-revise')
                ? null
                : (v) => _act(() => _repo.patchLive(_aid, allowRevise: v), action: 'allow-revise'),
          ),
      ],
      display: [
        if (_hidesKey(a, open: open) && (a.isExam || a.items.any((i) => i.keyed)))
          UChip(
            key: const ValueKey('live-toggle-key'),
            label: _showKey ? l10n.liveHideKey : l10n.liveShowKey,
            icon: _showKey ? AppIcons.eyeOff : AppIcons.eye,
            selected: _showKey,
            onSelected: (v) => _update(() => _showKey = v),
          ),
        // Exams: revealing also publishes scores and explanations (S-EXAM-02).
        if (canReveal || a.isExam)
          UChip(
            key: const ValueKey('live-reveal'),
            label: l10n.liveReveal,
            icon: AppIcons.keyRound,
            danger: true,
            selected: a.revealed,
            onSelected: _busy.contains('reveal') || settling
                ? null
                // A quick question asks for its key only when it has none yet; otherwise this is a plain on/off
                // (the key is changed with the change-key action).
                : (v) => v && quickChoice && !(item?.hasKey ?? false)
                      ? _setKey(reveal: true)
                      : _act(() => _repo.patchLive(_aid, revealed: v), action: 'reveal'),
          ),
        // A quick question's key can be set or changed at any time (the answers are re-marked).
        if (quickChoice && a.revealed)
          UButton.quiet(
            key: const ValueKey('live-change-key'),
            onPressed: _busy.contains('reveal') || settling ? null : () => _setKey(reveal: false),
            icon: AppIcons.pencil,
            label: Text(l10n.liveChangeKey),
          ),
        if (!a.anonymous)
          UChip(
            key: const ValueKey('live-show-names'),
            label: l10n.liveShowNames,
            icon: AppIcons.eye,
            danger: true,
            selected: a.showNames,
            onSelected: _busy.contains('show-names') || settling ? null : _setShowNames,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    // While it is live the channel itself says what moved (above).
    listenCourseChanged(
      ref,
      widget.courseId,
      'activities',
      _refreshSettled,
      // A write of this console brings the new state in its answer.
      active: () => mounted && _busy.isEmpty && ref.read(liveProvider(widget.courseId)).activities[_aid] == null,
      ledger: _ledger,
      onlyId: _aid,
    );
    final a = _activity;
    if (a == null) {
      final body = _loadError == null
          ? const ULoading()
          : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _refreshAll);
      if (widget.scrollHeader.isEmpty) return body;
      return ListView(
        children: [
          ...widget.scrollHeader,
          SizedBox(height: 320, child: body),
        ],
      );
    }
    if (a.isUnsupported) {
      return ListView(
        children: [
          ...widget.scrollHeader,
          const Padding(padding: EdgeInsets.all(16), child: UpdateNeeded.activity()),
        ],
      );
    }
    // M5-F05: a peer review has its own console (presenting groups, reviewers, ranking).
    if (a.isPeer) {
      return PeerConsole(courseId: widget.courseId, activity: a, onDone: widget.onDone, scrollHeader: widget.scrollHeader);
    }
    final liveAct = liveState.activities[_aid];
    final phase = liveAct?.phase ?? a.status;
    final stats = liveAct?.stats != null ? ActivityStats.fromJson(liveAct!.stats!) : _stats;
    final item = a.item;
    final open = phase == 'open';
    final showCorrect = _showKey || !_hidesKey(a, open: open);
    final settling = settlingStatuses.contains(phase);
    final canReveal = a.items.any((i) => i.canReveal);
    final quickChoice = a.isQuick && (item?.isChoice ?? false);
    // A make-up reopens the exam for a few: what runs is their window, not the class's old deadline, and there is nothing
    // to extend for the class.
    final windows = a.isExam && open ? ref.watch(examWindowsProvider((courseId: widget.courseId, activityId: _aid))).value : null;
    final makeup = windows?.makeupOpen ?? false;
    final makeupEnds = [for (final w in windows?.makeupNow ?? const <ExamWindow>[]) ?w.makeupEndsAt];
    final endsAt = makeup ? (makeupEnds.isEmpty ? null : makeupEnds.reduce(math.max)) : (liveAct?.endsAt ?? a.endsAt);
    // Time from each student's own start: `endsAt` is only the class end, and added time lengthens everybody's own.
    final personal = _personal;
    final durationSec = (liveAct?.isPersonal ?? false) ? liveAct!.durationSec : a.durationSec;
    final timed = !makeup && (personal ? (durationSec != null || endsAt != null) && windows?.generalEndedAt == null : endsAt != null);

    final header = _Header(
      activity: a,
      endsAt: endsAt,
      makeup: makeup,
      ownTime: personal && !makeup ? examOwnTimeText(l10n, zone, durationSec: durationSec, latestEndAt: endsAt) : null,
      phase: phase,
      offsetMs: liveState.offsetMs,
      answered: stats?.answeredCount ?? liveAct?.answeredCount ?? 0,
      roster: stats?.rosterCount,
      group: a.isGroup,
    );
    // A question being asked is the class's moment: its strip turns to ink, everyone a dot in it.
    final roster = stats?.rosterCount ?? 0;
    final together = open && !a.isExam && roster > 0;
    final dots = ClassDots(
      key: const ValueKey('class-dots'),
      total: roster,
      filled: stats?.answeredCount ?? 0,
      seed: '$_aid/${a.runNo}',
      maxDot: 18,
      maxHeight: 72,
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, group) in _controls(
          l10n,
          a,
          phase: phase,
          open: open,
          timed: timed,
          settling: settling,
          canReveal: canReveal,
          quickChoice: quickChoice,
          item: item,
          submitted: liveAct?.submittedCount,
          roster: stats?.rosterCount,
        ).indexed) ...[if (i > 0) const SizedBox(height: 8), group],
        if (open && personal && !makeup && durationSec != null) ...[
          const SizedBox(height: 8),
          Text(l10n.examTeachOwnTimeNote, key: const ValueKey('live-own-time-note'), style: Theme.of(context).textTheme.bodyMedium),
        ],
        if (open && personal && timed) ...[
          const SizedBox(height: 4),
          Text(l10n.examTeachExtendNote, key: const ValueKey('live-extend-note'), style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    );
    final items = a.isMultiItem ? a.items : [?item];
    // Sets and exams: every item, or one picked with the item row / ← → (SDD §22.25).
    final multi = a.isMultiItem && items.length > 1;
    final picked = multi && _itemIndex != null ? _itemIndex!.clamp(0, items.length - 1) : null;
    final shown = [
      for (var i = 0; i < items.length; i++)
        if (picked == null || picked == i) i,
    ];
    // Each question with its options and counts right below it (sets: one block per item).
    final questionAndChart = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (multi) ...[
          ItemNavigator(key: const ValueKey('console-item-nav'), count: items.length, index: picked, allowAll: true, onChanged: _pickItem),
          const SizedBox(height: 12),
        ],
        // SDD §22.57.2: one suggestion when the teacher stops the question; above everything it is about.
        if (ref.watch(appConfigProvider).decisionCardEnabled && supportsPeerInstruction(a) && (item?.hasKey ?? false))
          DecisionCardPanel(
            key: ValueKey('decision-$_aid-${a.runNo}'),
            activity: a,
            phase: phase,
            held: liveAct?.held ?? false,
            revealed: a.revealed,
            discussionEndsAt: liveAct?.discussionEndsAt,
            offsetMs: liveState.offsetMs,
          ),
        for (final i in shown)
          Padding(
            padding: EdgeInsets.only(bottom: i == shown.last ? 0 : 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Looking at one question only: which part it is in.
                if (a.isMultiItem) ?PartHeading.above(items, i, pageStart: picked != null),
                _QuestionPanel(key: ValueKey('question-$i'), item: items[i], index: a.isMultiItem ? i : null, showKey: showCorrect),
                const SizedBox(height: 12),
                _ChartPanel(
                  key: ValueKey('chart-$i'),
                  item: items[i],
                  texts: items[i].allowOther
                      ? _otherTexts[items[i].id] ?? const []
                      : [
                          for (final r in _responses)
                            if (r.itemId == items[i].id) ?r.answer.text,
                        ],
                  index: a.isMultiItem ? i : null,
                  stats: stats?.item(items[i].id),
                  showCorrect: showCorrect,
                  activityId: a.id,
                  closed: phase == 'closed',
                  onCluster: items[i].id == null
                      ? null
                      : () => context.push('/courses/${widget.courseId}/activities/${a.id}/clusters?item=${items[i].id}'),
                ),
              ],
            ),
          ),
        // SDD §22.54.3: ask for one line on why; the reasons are read once the question is closed.
        if (supportsPeerInstruction(a))
          ReasonsPanel(key: ValueKey('reasons-$_aid-${a.runNo}-$phase'), courseId: widget.courseId, activityId: _aid),
        // SDD §22.49: confidence, two votes and the transfer question; below the chart, where it can scroll.
        if (supportsPeerInstruction(a))
          PeerInstructionPanel(
            key: ValueKey('peer-instruction-$_aid-${a.runNo}'),
            courseId: widget.courseId,
            activity: a,
            phase: phase,
            discussionEndsAt: liveAct?.discussionEndsAt,
            offsetMs: liveState.offsetMs,
            revision: (phase, a.revealed, liveAct?.discussionEndsAt, liveAct?.confidence),
            answers: (stats?.answeredCount, identityHashCode(liveAct?.stats)),
            showCorrect: showCorrect,
          ),
      ],
    );
    // One item picked: only its answers (still numbered by the item list).
    final shownResponses = picked == null
        ? _responses
        : [
            for (final r in _responses)
              if (r.itemId == items[picked].id) r,
          ];
    Widget withKeys(Widget child) => ItemKeys(enabled: multi, onStep: (d) => _pickItem(stepItem(picked, d, items.length)), child: child);

    final size = WindowSize.of(context);
    final compact = size.isCompact;
    if (!compact && _sheetOpen) _closeSheet();
    // The panels keep their state (what was expanded or typed) when the window changes between one and two panes.
    final question = KeyedSubtree(key: _questionPanel, child: questionAndChart);
    if (compact) {
      return withKeys(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...widget.scrollHeader,
                    ClassBand(
                      on: together,
                      padding: together ? const EdgeInsets.fromLTRB(16, 12, 16, 12) : const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _CompactStatusRow(
                            activity: a,
                            endsAt: endsAt,
                            makeup: makeup,
                            ownTime: personal && !makeup
                                ? examOwnTimeText(l10n, zone, durationSec: durationSec, latestEndAt: endsAt)
                                : null,
                            phase: phase,
                            offsetMs: liveState.offsetMs,
                            answered: stats?.answeredCount ?? liveAct?.answeredCount ?? 0,
                            roster: stats?.rosterCount,
                            group: a.isGroup,
                            submitted: a.isExam ? liveAct?.submittedCount : null,
                          ),
                          if (a.isMultiItem || item == null || !titleRepeatsPrompt(a.title, item.prompt)) ...[
                            const SizedBox(height: 8),
                            Text(a.title, style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                          ],
                          if (together) ...[const SizedBox(height: 12), dots],
                          if (!_sheetOpen && _error != null) ...[const SizedBox(height: 8), ErrorBanner(error: _error)],
                        ],
                      ),
                    ),
                    if (together) const SizedBox(height: 8),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: question),
                    const RuleDivider(height: 32),
                    _ResponsesPanel(
                      key: _answersPanel,
                      items: items,
                      responses: shownResponses,
                      anonymous: _anonymous,
                      group: a.isGroup,
                      inline: true,
                      showCorrect: showCorrect,
                    ),
                  ],
                ),
              ),
            ),
            _compactBottomBar(context, l10n, a, phase: phase, open: open, settling: settling),
          ],
        ),
      );
    }
    Widget top({bool withDots = true}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClassBand(
          on: together,
          padding: !together
              ? const EdgeInsets.fromLTRB(16, 12, 16, 0)
              : withDots
              ? const EdgeInsets.all(16)
              : const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              if (together && withDots) ...[const SizedBox(height: 12), dots],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              controls,
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ],
    );
    final large = size == WindowSize.large;
    if (WindowSize.fitsPanesUnderHead(context)) {
      return withKeys(
        LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // In a short window the panes need the room; the figure is still in the head.
              top(withDots: box.maxHeight >= _dotsMinHeight * MediaQuery.textScalerOf(context).scale(14) / 14),
              const RuleDivider(height: 1),
              Expanded(
                child: TwoPanes(
                  firstFlex: large ? 3 : 1,
                  secondFlex: large ? 2 : 1,
                  dividerKey: large ? const ValueKey('console-two-columns') : null,
                  first: SingleChildScrollView(padding: const EdgeInsets.all(16), child: question),
                  second: _ResponsesPanel(
                    key: _answersPanel,
                    items: items,
                    responses: shownResponses,
                    anonymous: _anonymous,
                    group: a.isGroup,
                    showCorrect: showCorrect,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return withKeys(
      // Not a lazy list: a panel below the screen would lose its state when the window changes to one column.
      SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...widget.scrollHeader,
            top(),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: question),
            const RuleDivider(height: 32),
            _ResponsesPanel(
              key: _answersPanel,
              items: items,
              responses: shownResponses,
              anonymous: _anonymous,
              group: a.isGroup,
              inline: true,
              showCorrect: showCorrect,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact phone status row: status tag, countdown and answered count first so the chart stays in the first screen.
class _CompactStatusRow extends StatelessWidget {
  const _CompactStatusRow({
    required this.activity,
    required this.phase,
    required this.offsetMs,
    required this.answered,
    required this.endsAt,
    this.makeup = false,
    this.ownTime,
    this.roster,
    this.group = false,
    this.submitted,
  });

  final Activity activity;
  final int? endsAt;
  final bool makeup;
  final String? ownTime;
  final String phase;
  final int offsetMs;
  final int answered;
  final int? roster;
  final bool group;
  final int? submitted;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Wrap(
      key: const ValueKey('live-compact-status'),
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          liveRegion: true,
          container: true,
          child: PaperTag(
            actStatusLabel(l10n, phase),
            key: const ValueKey('live-phase'),
            variant: phase == 'open' ? PaperTagVariant.brick : PaperTagVariant.normal,
          ),
        ),
        if (phase == 'open' && (ownTime != null || endsAt != null || !makeup))
          ownTime != null
              ? Text(ownTime!, key: const ValueKey('live-own-time'), style: theme.textTheme.titleSmall)
              : endsAt == null
              ? Text(l10n.actNoLimit, key: const ValueKey('no-limit'), style: theme.textTheme.bodyMedium)
              : Countdown(key: ValueKey('cd-$endsAt'), endsAt: endsAt!, offsetMs: offsetMs, style: theme.textTheme.titleMedium),
        Text(
          group
              ? (roster == null ? l10n.liveAnsweredGroups(answered) : l10n.liveAnsweredGroupsOf(answered, roster!))
              : (roster == null ? l10n.liveAnsweredCount(answered) : l10n.liveAnsweredOf(answered, roster!)),
          key: const ValueKey('answered-count'),
          style: theme.textTheme.bodyMedium,
        ),
        if (submitted != null)
          Text(
            roster == null ? l10n.examSubmittedCount(submitted!) : l10n.examSubmittedOf(submitted!, roster!),
            key: const ValueKey('exam-submitted-count'),
            style: theme.textTheme.bodyMedium,
          ),
        if (activity.anonymous) PaperTag(l10n.actAnonymousShort),
        if (activity.isSet || activity.isQuick || activity.isGroup || activity.isExam)
          PaperTag(actKindLabel(l10n, activity), key: const ValueKey('live-kind')),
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
    required this.endsAt,
    this.makeup = false,
    this.ownTime,
    this.roster,
    this.group = false,
  });
  final Activity activity;

  /// What the countdown runs to; during a [makeup], the end of its last window.
  final int? endsAt;
  final bool makeup;

  /// Instead of a countdown, which would be nobody's: how long each student has, and the latest end.
  final String? ownTime;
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
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(activity.title, style: theme.textTheme.titleLarge),
        // Open / locked / closed is announced when it changes.
        Semantics(
          liveRegion: true,
          container: true,
          child: PaperTag(
            actStatusLabel(l10n, phase),
            key: const ValueKey('live-phase'),
            variant: phase == 'open' ? PaperTagVariant.brick : PaperTagVariant.normal,
          ),
        ),
        if (activity.anonymous) PaperTag(l10n.actAnonymousShort),
        if (activity.isSet || activity.isQuick || activity.isGroup || activity.isExam)
          PaperTag(actKindLabel(l10n, activity), key: const ValueKey('live-kind')),
        if (phase == 'open')
          ownTime != null
              ? Text(ownTime!, key: const ValueKey('live-own-time'), style: theme.textTheme.titleMedium)
              : endsAt == null
              ? makeup
                    ? const SizedBox.shrink()
                    : Text(l10n.actNoLimit, key: const ValueKey('no-limit'))
              : Countdown(key: ValueKey('cd-$endsAt'), endsAt: endsAt!, offsetMs: offsetMs, style: theme.textTheme.headlineMedium),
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
        MathText(
          it.isNumeric ? templateText(it.prompt) : it.prompt,
          textKey: ValueKey(index == null || index == 0 ? 'live-prompt' : 'live-prompt-$index'),
          style: theme.textTheme.titleMedium,
        ),
        if (it.mediaFileId != null && !it.isHotspot) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MediaImage(fileId: it.mediaFileId!),
          ),
        ],
        const SizedBox(height: 8),
        // The chart beside this lists the options with their counts and marks the key, so the options are
        // listed here only when they carry pictures (which the chart does not show).
        if (it.options.any((o) => o.mediaFileId != null))
          for (var i = 0; i < it.options.length; i++)
            URow(
              dense: true,
              padding: EdgeInsets.zero,
              leading: SizedBox(width: 28, child: Text(optionLetter(i), style: Theme.of(context).textTheme.titleMedium)),
              title: it.options[i].mediaFileId == null
                  ? MathText(it.options[i].label)
                  : Row(
                      children: [
                        Flexible(child: MathText(it.options[i].label)),
                        const SizedBox(width: 8),
                        MediaImage(fileId: it.options[i].mediaFileId!, height: 40),
                      ],
                    ),
              trailing: showKey && it.options[i].isCorrect == true ? Icon(AppIcons.check, color: context.appColors.success) : null,
            ),
      ],
    );
  }
}

class _ChartPanel extends StatelessWidget {
  const _ChartPanel({
    super.key,
    required this.item,
    required this.stats,
    required this.showCorrect,
    required this.activityId,
    required this.closed,
    this.index,
    this.texts = const [],
    this.onCluster,
  });
  final ActivityItem? item;

  /// An ordering item's diagnosis is read once answering has stopped (P1-31).
  final String activityId;
  final bool closed;

  /// Open the answers grouped by wording (SDD §22.54).
  final VoidCallback? onCluster;

  /// Text answers loaded for this item (open questions: the word cloud, T-LIVE-17).
  final List<String> texts;
  final ItemStats? stats;
  final bool showCorrect;

  /// Item number in a set (keys only: the question above already shows the number).
  final int? index;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final it = item;
    if (it == null) return const SizedBox.shrink();
    final s = stats;
    if (it.isOrdering) {
      return OrderingResults(
        key: ValueKey('console-order-${it.id}'),
        activityId: activityId,
        item: it,
        stats: s,
        closed: closed,
        countKey: ValueKey(index == null || index == 0 ? 'text-count' : 'text-count-$index'),
      );
    }
    if (it.isHotspot && it.mediaFileId != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.liveTextAnswers(s?.answeredCount ?? 0),
            key: ValueKey(index == null || index == 0 ? 'text-count' : 'text-count-$index'),
          ),
          const SizedBox(height: 8),
          HotspotImage(
            key: ValueKey('console-hotspot-${it.id}'),
            fileId: it.mediaFileId!,
            points: s?.points ?? const [],
            regions: showCorrect ? it.hotspot?.regions ?? const [] : const [],
          ),
        ],
      );
    }
    if (it.isNumeric) {
      return NumericResult(
        countKey: ValueKey(index == null || index == 0 ? 'text-count' : 'text-count-$index'),
        stats: s,
        showCorrect: showCorrect,
      );
    }
    if (!it.isChoice) {
      final count = Text(
        l10n.liveTextAnswers(s?.answeredCount ?? 0),
        key: ValueKey(index == null || index == 0 ? 'text-count' : 'text-count-$index'),
      );
      final terms = it.isImage ? const <CloudTerm>[] : WordCloudTerms.count(texts, max: 30);
      if (terms.isEmpty) return count;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          count,
          const SizedBox(height: 12),
          WordCloud(terms: terms, maxSize: 32),
          if (onCluster != null && texts.length > 1)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton.quiet(
                key: ValueKey(index == null || index == 0 ? 'open-clusters' : 'open-clusters-$index'),
                onPressed: onCluster,
                label: Text(l10n.clusterOpen),
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VoteBars(
          options: it.options,
          counts: s?.optionCounts ?? const {},
          answered: s?.answeredCount ?? 0,
          showCorrect: showCorrect,
          otherCount: it.allowOther ? (s?.otherCount ?? 0) : null,
        ),
        // T-QST-13: the "Other" texts (no names, D-05), folded until opened.
        if (it.allowOther && ((s?.otherCount ?? 0) > 0 || texts.isNotEmpty)) ...[
          const SizedBox(height: 8),
          OtherAnswers(texts: texts, count: s?.otherCount),
        ],
        if (showCorrect && s?.correctCount != null && s!.answeredCount > 0)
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

/// How many respondents [responses] come from: the list has one row per item answered, so a five-question paper
/// lists each student five times. Counts students (groups for a group activity); anonymous rows carry no id, so
/// then the item with the most answers stands in for the count.
@visibleForTesting
int respondentCount(List<ResponseEntry> responses, {bool group = false}) {
  final ids = <String>{};
  final perItem = <String, int>{};
  var unknown = false;
  for (final r in responses) {
    final id = group ? (r.groupId ?? r.userId) : r.userId;
    if (id == null) {
      unknown = true;
    } else {
      ids.add(id);
    }
    perItem[r.itemId] = (perItem[r.itemId] ?? 0) + 1;
  }
  if (!unknown) return ids.length;
  return perItem.values.fold(0, (m, n) => n > m ? n : m);
}

class _ResponsesPanel extends StatefulWidget {
  const _ResponsesPanel({
    super.key,
    required this.items,
    required this.responses,
    required this.anonymous,
    this.group = false,
    this.inline = false,
    this.showCorrect = true,
  });
  final List<ActivityItem> items;
  final List<ResponseEntry> responses;
  final bool anonymous;

  /// Group activities name the group (T-QST-09).
  final bool group;

  /// Part of an outer scroll view (compact) instead of scrolling itself.
  final bool inline;

  /// Whether correctness check/cross icons are displayed.
  final bool showCorrect;

  @override
  State<_ResponsesPanel> createState() => _ResponsesPanelState();
}

class _ResponsesPanelState extends State<_ResponsesPanel> {
  /// The inline list (part of an outer scroll view, so it cannot be lazy) shows the latest answers only until
  /// "show all": a big class would otherwise rebuild hundreds of rows on every update.
  static const _inlineCap = 30;
  bool _all = false;

  List<ActivityItem> get items => widget.items;
  List<ResponseEntry> get responses => widget.responses;
  bool get anonymous => widget.anonymous;
  bool get group => widget.group;
  bool get inline => widget.inline;

  Widget _tile(BuildContext context, ResponseEntry r) {
    final l10n = AppLocalizations.of(context);
    final index = items.indexWhere((i) => i.id == r.itemId);
    final item = index < 0 ? (items.isEmpty ? null : items.first) : items[index];
    final who = anonymous
        ? l10n.liveAnonymousRespondent
        : group
        ? [r.groupName ?? l10n.liveNoGroupName, if (r.displayName != null) r.displayName!].join(' · ')
        : (r.displayName ?? '–');
    final summary = r.answer.isImage ? (r.answer.note ?? '') : answerSummary(r.answer, item, otherText: l10n.liveOtherWithText);
    final prefix = items.length > 1 && index >= 0 ? '${l10n.actItemNo(index + 1)}: ' : '';
    return URow(
      key: ValueKey('resp-${r.id}'),
      dense: true,
      threeLine: r.answer.isImage,
      leading: switch (widget.showCorrect ? r.isCorrect : null) {
        true => Icon(AppIcons.circleCheck, color: context.appColors.success),
        false => Icon(AppIcons.circleX, color: context.appColors.danger),
        null => Icon(r.answer.isImage ? AppIcons.image : AppIcons.messageCircle),
      },
      title: Text(who),
      subtitle: r.answer.isImage
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (prefix.isNotEmpty) Text(prefix),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: MediaImage(
                    key: ValueKey('resp-image-${r.id}'),
                    fileId: r.answer.fileId!,
                    url: r.answer.fileUrl,
                    expired: r.answer.fileExpired,
                    height: 96,
                  ),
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
      child: Text(l10n.liveResponses(respondentCount(responses, group: widget.group)), style: Theme.of(context).textTheme.titleSmall),
    );
    final empty = Padding(
      padding: const EdgeInsets.all(24),
      child: Center(child: Text(l10n.liveNoResponses, key: const ValueKey('no-responses'))),
    );
    if (inline) {
      return Column(
        key: const ValueKey('responses'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (responses.isEmpty) empty,
          for (final r in _all ? responses : responses.take(_inlineCap)) _tile(context, r),
          if (!_all && responses.length > _inlineCap)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton.quiet(
                key: const ValueKey('responses-show-all'),
                onPressed: () => setState(() => _all = true),
                label: Text(l10n.liveShowAllResponses(responses.length)),
              ),
            ),
        ],
      );
    }
    // The heading scrolls with the answers: under a tall head (large text, a half-open foldable) little height is left.
    return ListView.builder(
      key: const ValueKey('responses'),
      itemCount: 1 + math.max(1, responses.length),
      itemBuilder: (context, i) => i == 0
          ? header
          : responses.isEmpty
          ? empty
          : _tile(context, responses[i - 1]),
    );
  }
}
