import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveEnvelope;
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/updates_stopped.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'item_nav.dart';
import 'projector_cursor.dart';
import 'quick_key_picker.dart';

/// How often the remote re-reads whether a projector is connected (cursor changes arrive live; this only catches a
/// projector that connected or went away). Skipped while nobody is using the app.
const remotePollInterval = Duration(seconds: 30);

/// The ways into the remote, and the slides when they are switched on, above the live console.
class RemoteEntry extends ConsumerWidget {
  const RemoteEntry({super.key, required this.courseId, this.bare = false});
  final String courseId;

  /// Just the buttons, without their own right-aligned row, so the caller can put them on the
  /// same row as the other live entries.
  final bool bare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(courseArchivedProvider(courseId))) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final buttons = <Widget>[
      if (ref.watch(appConfigProvider).slidesEnabled)
        UButton.quiet(
          key: const ValueKey('live-slides'),
          compact: true,
          icon: AppIcons.fileText,
          label: Text(l10n.slidesEntry),
          onPressed: () => context.push('/courses/$courseId/live/slides'),
        ),
      UButton.quiet(
        key: const ValueKey('live-remote'),
        compact: true,
        icon: AppIcons.presentation,
        label: Text(l10n.remoteEntry),
        onPressed: () => context.push('/courses/$courseId/live/remote'),
      ),
    ];
    if (bare) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < buttons.length; i++) ...[if (i > 0) const SizedBox(width: 8), buttons[i]],
        ],
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 8, children: buttons),
      ),
    );
  }
}

/// The teacher's phone as a projector remote (SDD §22.51.1): the question on the wall, and four large buttons —
/// open, stop, reveal, next — always in the same places. Opening, stopping and revealing are the console's own
/// calls; "which question is on the wall" is the cursor the projector of this same account follows. Staff only.
class ProjectorRemotePage extends ConsumerStatefulWidget {
  const ProjectorRemotePage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<ProjectorRemotePage> createState() => _ProjectorRemotePageState();
}

class _ProjectorRemotePageState extends ConsumerState<ProjectorRemotePage> {
  Activity? _activity;
  ActivityStats? _stats;
  String? _aid;
  int _item = 0;
  int _screens = 0;

  /// Saved questions in the order they were written.
  List<Activity> _ready = const [];
  bool _loaded = false;

  /// Busy per action (`open`, `reveal`, `move`), never one lock: stopping in particular must
  /// unlock "next" in the same frame, on stage.
  final Set<String> _busy = {};
  Object? _loadError;
  Object? _error;

  /// The question itself could not be read (not an action).
  Object? _activityError;
  late final _poll = PollLoop(delays: const [remotePollInterval], poll: _sync, onStopped: () => mounted ? setState(() {}) : null);
  StreamSubscription<LiveEnvelope>? _events;

  String get _cid => widget.courseId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);
  ProjectorRepository get _projector => ref.read(projectorRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _events = ref.read(liveProvider(_cid).notifier).events.listen(_onEvent);
    });
    _load();
    _poll.start();
  }

  @override
  void dispose() {
    _poll.stop();
    unawaited(_events?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final cursor = await _projector.get(_cid);
      if (!mounted) return;
      // Now, not after the reads below: a projector may announce itself meanwhile (_onEvent), and that is newer.
      setState(() => _screens = cursor.screens);
      await _loadReady();
      var aid = cursor.activityId;
      // No projector has said what it shows: the question being answered, else the next saved one.
      if (cursor.screens == 0) {
        final open = (await _repo.list(_cid, status: 'open')).items;
        aid = open.firstOrNull?.id ?? aid;
      }
      aid ??= _queue.firstOrNull?.id;
      if (!mounted) return;
      setState(() {
        _aid = aid;
        _item = aid == cursor.activityId ? cursor.item : 0;
        _loaded = true;
        _loadError = null;
      });
      await _loadActivity();
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _loadReady() async {
    final page = await _repo.list(_cid, status: 'ready');
    if (mounted) setState(() => _ready = page.items.reversed.toList());
  }

  /// The question on the wall. One that has gone (deleted) leaves the remote on the saved list.
  Future<void> _loadActivity() async {
    final id = _aid;
    if (id == null) return;
    try {
      final a = await _repo.get(id);
      final s = await _repo.stats(id);
      if (!mounted || id != _aid) return;
      setState(() {
        _activity = a;
        _stats = s;
        _activityError = null;
      });
    } on Object catch (e) {
      if (mounted && id == _aid) setState(() => _activityError = e);
    }
  }

  Future<void> _sync() async {
    final c = await _projector.get(_cid);
    if (!mounted) return;
    setState(() => _screens = c.screens);
  }

  void _onEvent(LiveEnvelope e) {
    if (e.type != projectorCursorEvent || !mounted) return;
    final c = ProjectorCursor.fromJson(e.data);
    // Own writes come back too; a change here means the projector was stepped with its keys or a clicker.
    setState(() => _screens = c.screens);
    if (_busy.contains('move') || c.activityId == null) return;
    _select(c.activityId!, c.item);
  }

  void _select(String aid, int item) {
    final changed = aid != _aid;
    setState(() {
      _aid = aid;
      _item = item;
      if (changed) {
        _activity = null;
        _stats = null;
        _error = null;
        _activityError = null;
      }
    });
    if (changed) unawaited(_loadActivity());
  }

  Future<void> _run(Future<void> Function() action, {String name = 'remote'}) async {
    if (_busy.contains(name)) return;
    setState(() {
      _busy.add(name);
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
  }

  /// Puts [aid] on the wall.
  Future<void> _move(String aid, int item) async {
    final c = await _projector.move(_cid, aid, item);
    if (!mounted) return;
    setState(() => _screens = c.screens);
    _select(aid, item);
  }

  Future<void> _open(String aid) => _run(name: 'open', () async {
    await _repo.open(aid);
    await _move(aid, _item);
    await Future.wait([_loadActivity(), _loadReady()]);
  });

  void _stop(String aid) {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    // Non-blocking stop, no navigation: the pending settlement registers and the phase flips to
    // closing in the same frame, so "next" (and the queue) unlock at once while settlement
    // finishes behind it; a failure lands on the question-bank row as settlement failed with a retry.
    final stopped = ref
        .read(liveProvider(_cid).notifier)
        .stopEntity(kind: 'activity', id: aid, title: _activity?.title ?? '', closeCall: () => _repo.close(aid));
    unawaited(_loadActivity());
    // One tap on stage, so the way back is offered instead of a question first.
    unawaited(
      stopped.then((stoppedOk) {
        if (!stoppedOk) return;
        toast.show(l10n.liveStopDone, actionLabel: l10n.liveStopUndo, duration: const Duration(seconds: 8), onAction: () => _open(aid));
      }),
    );
  }

  Future<void> _reveal(Activity a) async {
    final item = a.item;
    // A quick question without a key asks for it first, like the console.
    List<String>? key;
    if (a.isQuick && (item?.isChoice ?? false) && !(item?.hasKey ?? false)) {
      key = await showQuickKeyPicker(
        context,
        multi: item!.type == 'multi',
        confirmLabel: AppLocalizations.of(context).liveRevealConfirm,
        offerSkip: false,
      );
      if (key == null || !mounted) return;
    }
    await _run(name: 'reveal', () async {
      await _repo.patchLive(a.id, revealed: true, correct: key);
      await _loadActivity();
    });
  }

  /// What "next" may put on the wall: saved questions, never an exam or a peer review.
  List<Activity> get _queue => [
    for (final a in _ready)
      if (!a.isExam && !a.isPeer && a.id != _aid) a,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Settling ends with the activity leaving the live state: the result is then read from the server.
    ref.listen<LiveActivity?>(liveProvider(_cid).select((s) => _aid == null ? null : s.activities[_aid]), (prev, next) {
      if (prev != null && next == null) unawaited(_loadActivity());
      if (prev != null && next != null && prev.phase != next.phase) unawaited(_loadActivity());
    });
    return UPage(
      title: Text(l10n.remoteTitle),
      largeTitle: false,
      leading: UBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/courses/$_cid/live')),
      body: _loadError != null
          ? ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : !_loaded
          ? const ULoading()
          : _body(context, l10n),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final live = ref.watch(liveProvider(_cid));
    final a = _activity?.id == _aid ? _activity : null;
    final liveAct = _aid == null ? null : live.activities[_aid];
    final phase = liveAct?.phase ?? a?.status;
    final revealed = liveAct?.revealed ?? a?.revealed ?? false;
    final items = a == null ? 0 : (a.isMultiItem ? a.items.length : 1);
    final index = items == 0 ? 0 : _item.clamp(0, items - 1);
    final prompt = a == null || a.items.isEmpty ? null : a.items[index.clamp(0, a.items.length - 1)].prompt;
    final answered = liveAct?.answeredCount ?? _stats?.answeredCount ?? 0;
    final roster = _stats?.rosterCount;
    // Exams (extensions, make-ups, publishing) and peer reviews have their own controls.
    final runs = a != null && !a.isExam && !a.isPeer;
    final canOpen = runs && (phase == 'ready' || phase == 'closed');
    final canStop = runs && phase == 'open';
    final canReveal = runs && !revealed && (phase == 'open' || phase == 'closed') && a.items.any((i) => i.canReveal);
    final moreItems = index < items - 1;
    final queue = _queue;
    final canNext = moreItems || queue.isNotEmpty;
    // The usual next press is the filled button.
    final suggested = canOpen && phase == 'ready'
        ? 'open'
        : canStop
        ? 'stop'
        : canReveal
        ? 'reveal'
        : 'next';

    Widget button(String id, IconData icon, String label, VoidCallback? onPressed) => Expanded(
      child: SizedBox(
        height: 76,
        child: UButton(
          key: ValueKey('remote-$id'),
          variant: suggested == id && onPressed != null ? UButtonVariant.primary : UButtonVariant.secondary,
          expand: true,
          icon: icon,
          // Only the size: a text theme style would bring its own ink colour onto the filled button.
          label: Text(
            label,
            style: TextStyle(fontSize: theme.textTheme.titleLarge?.fontSize, fontWeight: FontWeight.w700),
          ),
          onPressed: _busy.contains(id) ? null : onPressed,
        ),
      ),
    );

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageColumn(
            width: PageWidth.task,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                key: ValueKey(_screens > 0 ? 'remote-screen-on' : 'remote-screen-off'),
                children: [
                  Icon(_screens > 0 ? AppIcons.presentation : AppIcons.wifiOff, size: 20, color: _screens > 0 ? c.success : c.caution),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_screens > 0 ? l10n.remoteScreenOn : l10n.remoteScreenOff)),
                ],
              ),
            ),
          ),
          Expanded(
            child: PageInsets(
              width: PageWidth.task,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              builder: (context, padding) => ListView(
                padding: padding,
                children: [
                  if (a == null && _aid != null && _activityError == null)
                    const ULoading()
                  else if (a != null) ...[
                    Text(
                      [actStatusLabel(l10n, phase!), if (revealed) l10n.remoteRevealed].join(' · '),
                      key: const ValueKey('remote-phase'),
                      style: theme.textTheme.titleMedium?.copyWith(color: phase == 'open' ? c.success : c.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      prompt ?? a.title,
                      key: const ValueKey('remote-prompt'),
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      roster == null ? l10n.liveAnsweredCount(answered) : l10n.liveAnsweredOf(answered, roster),
                      key: const ValueKey('remote-answered'),
                      style: theme.textTheme.titleLarge,
                    ),
                    if (items > 1) ...[
                      const SizedBox(height: 12),
                      ItemNavigator(
                        key: const ValueKey('remote-item-nav'),
                        count: items,
                        index: index,
                        onChanged: (i) {
                          if (i != null) _run(name: 'move', () => _move(a.id, i));
                        },
                      ),
                    ],
                    if (!runs) ...[const SizedBox(height: 12), Text(l10n.remoteConsoleOnly)],
                  ] else if (_aid == null && queue.isEmpty)
                    Text(l10n.remoteNothing, key: const ValueKey('remote-nothing')),
                  ErrorBanner(
                    error: _activityError,
                    onRetry: () {
                      setState(() => _activityError = null);
                      _loadActivity();
                    },
                  ),
                  ErrorBanner(error: _error),
                  if (_poll.stopped)
                    UpdatesStopped(
                      onRetry: () {
                        _poll.retry();
                        setState(() {});
                      },
                    ),
                  if (queue.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(l10n.remoteUpNext, style: theme.textTheme.labelLarge?.copyWith(color: c.muted)),
                    for (final q in queue)
                      URow(
                        key: ValueKey('remote-ready-${q.id}'),
                        leading: Icon(actIcon(q)),
                        title: Text(q.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                        onTap: _busy.contains('move') ? null : () => _run(name: 'move', () => _move(q.id, 0)),
                      ),
                  ],
                ],
              ),
            ),
          ),
          // Pinned at the bottom, under the thumb: "stopped, undo" must not lie on "next".
          PageColumn(
            width: PageWidth.task,
            child: UKeepClear(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        button(
                          'open',
                          AppIcons.play,
                          phase == 'closed' ? l10n.remoteReopen : l10n.remoteOpen,
                          canOpen ? () => _open(a.id) : null,
                        ),
                        const SizedBox(width: 12),
                        button('stop', AppIcons.square, l10n.liveStop, canStop ? () => _stop(a.id) : null),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        button('reveal', AppIcons.eye, l10n.remoteReveal, canReveal ? () => _reveal(a) : null),
                        const SizedBox(width: 12),
                        button(
                          'next',
                          AppIcons.chevronRight,
                          l10n.remoteNext,
                          canNext ? () => _run(name: 'next', () => moreItems ? _move(a!.id, index + 1) : _move(queue.first.id, 0)) : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
