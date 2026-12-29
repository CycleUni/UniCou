import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/projector_scale.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/projector_chrome.dart';
import '../../shared/widgets/projector_countdown.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/media_image.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../exam/exam_windows.dart';
import '../learning/rounds_chart.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/numeric.dart';
import '../question_types/numeric_answer.dart';
import '../question_types/ordering_results.dart';
import 'auto_fit_text.dart';
import 'item_nav.dart';
import 'other_texts.dart';
import 'projector_media.dart';
import 'vote_bars.dart';
import 'word_cloud.dart';

/// T-LIVE-09 projector: large type, high contrast, the question, countdown, answered count and either
/// the vote chart (choice) or the answer wall (T-LIVE-10, text). Names stay hidden unless the teacher
/// turned on "show names" (D-21) — the server leaves them out of the `projector` view otherwise.
/// Sets and exams show one item at a time: previous / next, the item numbers and ← → (SDD §22.25).
class ProjectorPage extends ConsumerStatefulWidget {
  const ProjectorPage({
    super.key,
    required this.courseId,
    required this.activityId,
    this.initialItem = 0,
    this.holdUntilOpen = false,
    this.onItemChanged,
  });
  final String courseId;
  final String activityId;

  /// Cover the question until it has been opened (the phone remote put it up, SDD §22.51.1).
  final bool holdUntilOpen;

  /// The item was changed on this screen (buttons, keys, clicker).
  final ValueChanged<int>? onItemChanged;

  /// The item to start on (sets and exams).
  final int initialItem;

  @override
  ConsumerState<ProjectorPage> createState() => _ProjectorPageState();
}

class _ProjectorPageState extends ConsumerState<ProjectorPage> {
  Activity? _activity;
  ActivityStats? _stats;
  List<ResponseEntry> _wall = const [];
  late final _wallGate = ReloadGate(_loadWall);

  /// T-QST-13: the "Other" texts of the item on screen ([_otherItem]), every page.
  List<String> _other = const [];
  String? _otherItem;
  late final _otherGate = ReloadGate(_loadOther);
  bool _loadingOther = false;
  bool _otherDirty = false;

  /// Open text answers as a word cloud (T-LIVE-17) instead of cards.
  bool _cloud = false;
  LiveController? _live;
  final _wallScroll = ScrollController();

  /// Whether the last fetch worked: a failure is shown in the status badge, the old data stays.
  ProjectorSync _sync = const ProjectorSync();

  /// The item on screen (sets and exams; always 0 otherwise).
  late int _index = widget.initialItem < 0 ? 0 : widget.initialItem;

  /// The items in order: every item of a set or exam, else the one question.
  List<ActivityItem> get _items {
    final a = _activity;
    if (a == null) return const [];
    return a.isMultiItem ? a.items : [?a.item];
  }

  /// The item on screen, `_index` kept within the items.
  ActivityItem? get _current {
    final items = _items;
    if (items.isEmpty) return null;
    return items[_index.clamp(0, items.length - 1)];
  }

  /// The item whose answers the wall shows: sets and exams ask for one item, a question for all.
  String? get _wallItem => (_activity?.isMultiItem ?? false) ? _current?.id : null;

  bool get _currentIsOpenText {
    final i = _current;
    return i != null && !i.isChoice && !i.isHotspot && !i.isNumeric && !i.isOrdering;
  }

  /// Answers are listed for open questions.
  bool get _currentNeedsWall => _currentIsOpenText;

  /// A single choice offering "Other" lists the free answers (T-QST-13).
  bool get _currentNeedsOther => _current?.allowOther ?? false;

  void _goTo(int? i) {
    final n = _items.length;
    if (i == null || n == 0) return;
    final next = i.clamp(0, n - 1);
    if (next == _index.clamp(0, n - 1)) return;
    _show(next);
    widget.onItemChanged?.call(next);
  }

  void _show(int next) {
    setState(() {
      _index = next;
      _wall = const [];
    });
    if (_currentNeedsWall) _wallGate.now();
    if (_currentNeedsOther) _loadOther();
  }

  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.enterProjector();
    });
    _refresh();
  }

  @override
  void didUpdateWidget(ProjectorPage old) {
    super.didUpdateWidget(old);
    if (old.activityId != widget.activityId) {
      // The remote moved to another activity: nothing of the last one stays on screen.
      _activity = null;
      _stats = null;
      _wall = const [];
      _other = const [];
      _otherItem = null;
      _cloud = false;
      _index = widget.initialItem < 0 ? 0 : widget.initialItem;
      _refresh();
    } else if (old.initialItem != widget.initialItem && widget.initialItem != _index) {
      _show(widget.initialItem < 0 ? 0 : widget.initialItem);
    }
  }

  @override
  void dispose() {
    // Back to the console view (no projector-only pushes while nobody projects).
    _live?.leaveProjector();
    _wallGate.dispose();
    _otherGate.dispose();
    _wallScroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final id = widget.activityId;
    try {
      final a = await _repo.get(id);
      final s = await _repo.stats(id);
      if (!mounted || id != widget.activityId) return;
      setState(() {
        _activity = a;
        _stats = s;
        _sync = _sync.ok();
      });
      await Future.wait([if (_currentNeedsWall) _wallGate.now(), if (_currentNeedsOther) _loadOther()]);
    } on Object {
      // Keep what is on screen (the next live change refreshes) but say the data may be stale.
      _markFailed();
    }
  }

  void _markFailed() {
    if (mounted) setState(() => _sync = _sync.fail(retry: _refresh));
  }

  Future<void> _loadWall() async {
    final id = widget.activityId;
    final item = _wallItem;
    try {
      // Every page: a large class has more than one (100 answers each).
      final entries = await loadItemResponses(_repo, id, item, view: 'projector');
      // Stepped to another item meanwhile: drop these answers, the step has asked for the new item's.
      if (!mounted || id != widget.activityId || item != _wallItem) return;
      setState(() {
        _wall = entries;
        _sync = _sync.ok();
      });
    } on Object {
      _markFailed(); // keep the wall
    }
  }

  /// The "Other" texts of the item on screen, every page, never names (D-05); a change during a read is one more after it.
  Future<void> _loadOther() async {
    if (_loadingOther) {
      _otherDirty = true;
      return;
    }
    _loadingOther = true;
    try {
      do {
        _otherDirty = false;
        final item = _current;
        final id = item?.id;
        if (item == null || id == null || !item.allowOther) return;
        final texts = await loadOtherTexts(_repo, widget.activityId, id, view: 'projector');
        if (!mounted) return;
        if (_current?.id != id) {
          _otherDirty = true;
          continue;
        }
        setState(() {
          _other = texts;
          _otherItem = id;
          _sync = _sync.ok();
        });
      } while (_otherDirty && mounted);
    } on Object {
      _markFailed(); // keep the texts
    } finally {
      _loadingOther = false;
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    final a = _activity;
    if (next == null) {
      if (prev != null) _refresh();
      return;
    }
    if (a != null) {
      setState(
        () => _activity = a.copyWith(
          status: next.phase,
          revealed: next.revealed,
          endsAt: next.endsAt,
          clearEndsAt: next.endsAt == null,
          showNames: next.showNames != prev?.showNames ? next.showNames : null,
        ),
      );
      if (_currentNeedsWall) {
        // Names must come and go at once, and the last answers with the end; one answer after another shares a read.
        if (next.showNames != prev?.showNames || next.phase != prev?.phase) {
          _wallGate.now();
        } else if (prev?.answeredCount != next.answeredCount) {
          _wallGate.poke();
        }
      }
      // T-QST-13: a student switching to or from "Other" keeps the answer count but moves the "Other" count.
      if (_currentNeedsOther) {
        if (otherCountsKey(prev?.stats) != otherCountsKey(next.stats) || next.phase != prev?.phase) {
          _otherGate.now();
        } else if (prev?.answeredCount != next.answeredCount) {
          _otherGate.poke();
        }
      }
      // A quick question's key may be set at reveal time (or changed later): fetch the options again.
      if ((next.revealed && !(prev?.revealed ?? false)) || (prev != null && !identical(next.items, prev.items))) _refresh();
    }
  }

  /// The part under the question. Choices: the bars scale down together to fit (and never scroll); open answers
  /// scroll, as there is no telling how many there are. While an exam is being written it shows how many answered,
  /// never the distribution, the "Other" texts or the answers (SDD §22.25).
  Widget _results(
    BuildContext context, {
    required ActivityItem item,
    required ItemStats? itemStats,
    required bool hidden,
    required bool examOpen,
    required bool revealed,
    required bool closed,
  }) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    if (hidden) {
      return Text(
        examOpen ? l10n.liveExamResultsLater : l10n.examProjectorPending,
        key: ValueKey(examOpen ? 'projector-exam-later' : 'projector-exam-pending'),
        style: theme.textTheme.headlineSmall?.copyWith(color: c.muted),
      );
    }
    if (item.isOrdering) {
      return OrderingResults(
        key: ValueKey('projector-order-${item.id}'),
        activityId: widget.activityId,
        item: item,
        stats: itemStats,
        closed: closed,
        revealed: revealed,
        projector: true,
        countKey: const ValueKey('projector-order-count'),
      );
    }
    if (item.isNumeric) {
      return NumericResult(countKey: ValueKey('projector-numeric-${item.id}'), stats: itemStats, showCorrect: revealed, large: true);
    }
    if (item.isHotspot && item.mediaFileId != null) {
      // The picture without anyone's taps until the teacher reveals: dots would give the place away.
      return LayoutBuilder(
        builder: (context, box) => HotspotImage(
          key: ValueKey('projector-hotspot-${item.id}'),
          fileId: item.mediaFileId!,
          maxHeight: box.maxHeight,
          zoomable: false,
          points: revealed ? itemStats?.points ?? const [] : const [],
          regions: revealed ? item.hotspot?.regions ?? const [] : const [],
        ),
      );
    }
    if (item.isChoice) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            flex: 3,
            child: _BarsGrid(
              key: ValueKey('projector-bars-${item.id}'),
              options: [
                ...item.options,
                if (item.allowOther) ActivityOption(id: VoteBars.otherId, label: l10n.liveOtherOption),
              ],
              counts: {...?itemStats?.optionCounts, if (item.allowOther) VoteBars.otherId: itemStats?.otherCount ?? 0},
              answered: itemStats?.answeredCount ?? 0,
              showCorrect: revealed,
              controller: _wallScroll,
            ),
          ),
          // T-QST-13: the "Other" texts, folded until the teacher opens them; never names.
          if (item.allowOther)
            Flexible(
              child: SingleChildScrollView(
                child: OtherAnswers(
                  key: ValueKey('projector-other-${item.id}'),
                  large: true,
                  count: itemStats?.otherCount,
                  texts: _otherItem == item.id ? _other : const [],
                ),
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!item.isImage)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                UChip(
                  key: const ValueKey('wall-mode-cards'),
                  label: l10n.wordCloudCards,
                  selected: !_cloud,
                  showCheck: false,
                  onSelected: (_) => setState(() => _cloud = false),
                ),
                const SizedBox(width: 8),
                UChip(
                  key: const ValueKey('wall-mode-cloud'),
                  label: l10n.wordCloud,
                  selected: _cloud,
                  showCheck: false,
                  onSelected: (_) => setState(() => _cloud = true),
                ),
              ],
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            controller: _wallScroll,
            child: _cloud && !item.isImage
                ? WordCloud(
                    terms: WordCloudTerms.count([for (final e in _wall) ?e.answer.text]),
                    minSize: 22,
                    maxSize: 72,
                    emptyText: l10n.liveProjectorWaiting,
                  )
                : _AnswerWall(entries: _wall),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final live = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[widget.activityId]), _onLive);
    // The key or the names shown after the question closed: the live channel no longer holds it.
    ref.listen<int?>(liveProvider(widget.courseId).select((s) => s.changedRevision['activities']), (_, _) {
      final live = ref.read(liveProvider(widget.courseId));
      if (live.changedId['activities'] == widget.activityId && live.activities[widget.activityId] == null) _refresh();
    });
    final a = _activity;
    final liveAct = live.activities[widget.activityId];
    final stats = liveAct?.stats != null ? ActivityStats.fromJson(liveAct!.stats!) : _stats;
    final phase = liveAct?.phase ?? a?.status ?? 'open';
    final items = _items;
    final multi = a != null && a.isMultiItem && items.length > 1;
    final item = _current;
    final itemStats = stats?.item(item?.id);
    final endsAt = liveAct?.endsAt ?? a?.endsAt;
    // Time from each student's own start: no countdown is everybody's.
    final ownTime = phase == 'open' && (liveAct?.isPersonal ?? a?.exam?.isPersonal ?? false)
        ? examOwnTimeText(l10n, zone, durationSec: liveAct?.durationSec ?? a?.durationSec, latestEndAt: endsAt)
        : null;
    final examOpen = (a?.isExam ?? false) && phase == 'open';
    // T-EXAM-14: results stay hidden while any student still has extra time or a make-up to come.
    final windowsPending =
        (a?.isExam ?? false) &&
        (ref.watch(examWindowsProvider((courseId: widget.courseId, activityId: widget.activityId))).value?.pendingCount ?? 0) > 0;
    final answeredText = stats == null
        ? l10n.liveAnsweredCount(itemStats?.answeredCount ?? 0)
        : (a?.isGroup ?? false)
        ? l10n.liveAnsweredGroupsOf(stats.answeredCount, stats.rosterCount)
        : l10n.liveAnsweredOf(stats.answeredCount, stats.rosterCount);
    // SDD §22.49: between the votes (and during the second) the distribution stays off the screen.
    final discussEnd = liveAct?.discussionEndsAt;
    final revealedNow = liveAct?.revealed ?? a?.revealed ?? false;
    final betweenVotes = phase == 'open' && discussEnd != null && !revealedNow;
    final peerQuestion = a != null && !a.isMultiItem && !a.isExam && !a.isGroup && (item?.isChoice ?? false);
    // While a choice question takes answers the wall says how many are in, never what they chose (nobody follows the crowd);
    // the votes come with the reveal or the close. SDD §22.57.2: a neutral screen while the teacher reads the decision card.
    final confirming = phase == 'open' && (liveAct?.held ?? false) && !revealedNow;
    final gathering = phase == 'open' && !revealedNow && !examOpen && !windowsPending && (item?.isChoice ?? false);
    // A quick question's title is its prompt: say it once.
    final title = a?.title.trim() ?? '';
    final held = widget.holdUntilOpen && a != null && const {'draft', 'ready', 'scheduled'}.contains(phase);
    final showTitle = !held && item != null && title.isNotEmpty && title != item.prompt.trim();
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final c = context.appColors;
          return ProjectorShell(
            courseId: widget.courseId,
            title: showTitle ? title : null,
            sync: _sync,
            empty: held
                ? ProjectorEmpty(key: const ValueKey('projector-held'), text: l10n.remoteHeldTitle, hint: l10n.remoteHeldHint)
                : null,
            // Sets and exams: Space, → and PageDown go to the next item, ← and PageUp to the previous.
            onStep: multi && !held ? (d) => _goTo(stepItem(_index.clamp(0, items.length - 1), d, items.length)) : null,
            // The answer wall, and a long list of options, scroll: the keys page them.
            pager: _currentNeedsWall || (_current?.options.length ?? 0) > 6 ? _wallScroll : null,
            // The time left (or the phase) on the right of the top strip.
            trailing: ownTime != null
                ? Text(ownTime, key: const ValueKey('projector-own-time'), style: theme.textTheme.titleLarge)
                : phase == 'open' && endsAt != null
                ? ProjectorCountdown(
                    key: ValueKey('cd-$endsAt'),
                    endsAt: endsAt,
                    offsetMs: live.offsetMs,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  )
                : phase != 'open'
                ? Text(
                    actStatusLabel(l10n, phase),
                    key: const ValueKey('projector-phase'),
                    style: theme.textTheme.titleLarge?.copyWith(color: c.brick),
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (multi) ...[
                  const SizedBox(height: 8),
                  ItemNavigator(
                    key: const ValueKey('projector-item-nav'),
                    count: items.length,
                    index: _index.clamp(0, items.length - 1),
                    onChanged: _goTo,
                    large: true,
                  ),
                ],
                if (!held && (a?.isMultiItem ?? false))
                  if (item?.section case final part?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        header: true,
                        child: Text(
                          part,
                          key: const ValueKey('projector-section'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(color: c.inkSoft),
                        ),
                      ),
                    ),
                Expanded(
                  child: item == null
                      ? const ULoading()
                      : LayoutBuilder(
                          builder: (context, box) {
                            // The question gets a share of the height (and shrinks its type to fit, scrolling only
                            // at the floor); the results take the rest and scale down, so nothing needs scrolling.
                            final height = box.maxHeight - 16;
                            // A hotspot's picture is the result chart itself.
                            final hasMedia = item.mediaFileId != null && !item.isHotspot;
                            return Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  AutoFitText(
                                    item.isNumeric ? templateText(item.prompt) : item.prompt,
                                    textKey: const ValueKey('projector-prompt'),
                                    style: theme.textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w700, height: 1.35),
                                    minFontSize: 18,
                                    maxHeight: height * (hasMedia ? 0.26 : 0.36),
                                  ),
                                  if (hasMedia) ...[
                                    const SizedBox(height: 12),
                                    ProjectorMedia(fileId: item.mediaFileId!, maxHeight: height * 0.3, maxWidth: box.maxWidth),
                                  ],
                                  if (!gathering || betweenVotes || confirming) ...[
                                    const SizedBox(height: 12),
                                    Text(
                                      answeredText,
                                      key: const ValueKey('projector-answered'),
                                      style: theme.textTheme.titleMedium?.copyWith(color: c.muted),
                                    ),
                                  ],
                                  if (multi)
                                    Text(
                                      l10n.liveItemAnswered(itemStats?.answeredCount ?? 0),
                                      key: const ValueKey('projector-item-answered'),
                                      style: theme.textTheme.titleMedium?.copyWith(color: c.muted),
                                    ),
                                  const SizedBox(height: 24),
                                  Expanded(
                                    child: confirming
                                        ? ProjectorStage(
                                            key: const ValueKey('projector-confirming'),
                                            title: l10n.decisionProjectorConfirming,
                                          )
                                        : betweenVotes
                                        ? ProjectorRoundWait(
                                            discussionEndsAt: discussEnd,
                                            offsetMs: live.offsetMs,
                                            discussing: live.serverNow() < discussEnd,
                                            onDone: () => setState(() {}),
                                          )
                                        : gathering
                                        ? _ClassAnswering(
                                            key: const ValueKey('projector-answering'),
                                            item: item,
                                            answered: stats?.answeredCount ?? liveAct?.answeredCount ?? 0,
                                            roster: stats?.rosterCount ?? liveAct?.rosterCount ?? 0,
                                            seed: '${widget.activityId}/${liveAct?.runNo ?? a?.runNo ?? 1}',
                                            controller: _wallScroll,
                                          )
                                        : _results(
                                            context,
                                            item: item,
                                            itemStats: itemStats,
                                            hidden: examOpen || windowsPending,
                                            examOpen: examOpen,
                                            revealed: liveAct?.revealed ?? a!.revealed,
                                            closed: phase == 'closed',
                                          ),
                                  ),
                                  if (peerQuestion && revealedNow)
                                    ProjectorRounds(key: ValueKey('projector-rounds-${a.id}'), activityId: a.id, options: item.options),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A choice question while the class answers: the options as they stand, and below them everyone as a dot, lighting up as
/// their answers come in, with the figure beside them. On the reveal the same dots gather into their options ([_BarsGrid]).
class _ClassAnswering extends StatelessWidget {
  const _ClassAnswering({super.key, required this.item, required this.answered, required this.roster, required this.seed, this.controller});

  final ActivityItem item;
  final int answered;
  final int roster;
  final String seed;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 720;
        final figure = Semantics(
          label: l10n.liveAnsweredOf(answered, roster),
          excludeSemantics: true,
          child: Text.rich(
            key: const ValueKey('projector-answered'),
            TextSpan(
              text: '$answered',
              style: theme.textTheme.displayLarge?.numerals.copyWith(height: 1),
              children: [
                if (roster > 0)
                  TextSpan(
                    text: ' / $roster',
                    style: theme.textTheme.titleLarge?.copyWith(color: c.muted, fontWeight: FontWeight.w400),
                  ),
              ],
            ),
          ),
        );
        final dots = ClassDots(
          key: const ValueKey('class-dots'),
          total: roster,
          filled: answered,
          seed: seed,
          maxDot: 44,
          maxHeight: box.maxHeight * (wide ? 0.36 : 0.28),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _BarsGrid(
                key: ValueKey('projector-options-${item.id}'),
                options: [
                  ...item.options,
                  if (item.allowOther) ActivityOption(id: VoteBars.otherId, label: l10n.liveOtherOption),
                ],
                counts: const {},
                answered: 0,
                showCorrect: false,
                showVotes: false,
                controller: controller,
              ),
            ),
            const SizedBox(height: 16),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: dots),
                  const SizedBox(width: 48),
                  figure,
                ],
              )
            else ...[
              figure,
              const SizedBox(height: 16),
              dots,
            ],
          ],
        );
      },
    );
  }
}

/// The bars of a choice question in the room left for them. Few options: one column, scaled down together when the
/// room is short. Many: split into two or three equal columns ([projectorColumns]) so the rows stay at a readable
/// size instead of shrinking away. Only when even three columns would shrink below the floor does the area scroll,
/// at full size (a last resort: rows are never shrunk below ~70 %).
class _BarsGrid extends StatelessWidget {
  const _BarsGrid({
    super.key,
    required this.options,
    required this.counts,
    required this.answered,
    required this.showCorrect,
    this.showVotes = true,
    this.controller,
  });

  final List<ActivityOption> options;
  final Map<String, int> counts;
  final int answered;
  final bool showCorrect;

  /// False while the class still answers: the options alone.
  final bool showVotes;

  /// Pages the area with the projector keys when it has to scroll.
  final ScrollController? controller;

  static const _minScale = 0.7;
  static const _columnGap = 40.0;

  /// A column needs room for the letter, the widest count ("12 votes · 100%", measured) and a bar of at least ~140 px;
  /// narrower than that the label wraps to pieces, so fewer columns (up to three) however many options there are.
  int _fittingColumns(BuildContext context, double width) {
    final l10n = AppLocalizations.of(context);
    final style = Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700);
    final painter = TextPainter(
      text: TextSpan(text: l10n.liveVotes(math.max(answered, 99), 100), style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final needed = _ProjectorBars.letterColumn + 20 + painter.width + 140;
    painter.dispose();
    return ((width + _columnGap) / (needed + _columnGap)).floor().clamp(1, 3);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final rowHeight = _ProjectorBars.rowHeight(context, options, showCorrect: showCorrect, showVotes: showVotes);
        final cols = projectorColumns(
          count: options.length,
          availableHeight: box.maxHeight,
          rowHeight: rowHeight,
          minScale: _minScale,
          maxColumns: _fittingColumns(context, box.maxWidth),
        );
        final per = (options.length / cols).ceil();
        final grid = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var k = 0; k < cols; k++) ...[
              if (k > 0) const SizedBox(width: _columnGap),
              Expanded(
                child: _ProjectorBars(
                  key: ValueKey('projector-bars-col-$k'),
                  options: options.sublist(math.min(k * per, options.length), math.min((k + 1) * per, options.length)),
                  startIndex: k * per,
                  counts: counts,
                  answered: answered,
                  showCorrect: showCorrect,
                  showVotes: showVotes,
                  most: options.map((o) => counts[o.id] ?? 0).fold(0, math.max),
                ),
              ),
            ],
          ],
        );
        // Still too many for three columns at the floor: full-size rows that scroll.
        if (box.hasBoundedHeight && (_ProjectorBars._phone(context) || box.maxHeight / (per * rowHeight) < _minScale)) {
          return SingleChildScrollView(controller: controller, child: grid);
        }
        return Align(
          alignment: AlignmentDirectional.topStart,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.topStart,
            child: SizedBox(width: box.maxWidth, child: grid),
          ),
        );
      },
    );
  }
}

/// The vote chart for the room: per option a framed letter (the option text beside it only when it says more
/// than the letter, so quick questions read "A", not "A A"), a dot a vote and "n votes · p%". After the reveal
/// the correct options turn green with a check and the others dim; correct is never shown by color alone.
class _ProjectorBars extends StatelessWidget {
  const _ProjectorBars({
    super.key,
    required this.options,
    required this.counts,
    required this.answered,
    required this.showCorrect,
    required this.showVotes,
    required this.most,
    this.startIndex = 0,
  });

  final List<ActivityOption> options;
  final Map<String, int> counts;
  final int answered;
  final bool showCorrect;
  final bool showVotes;

  /// The largest count of all the options: the dots are the same size in every row.
  final int most;

  /// The position of the first of [options] among all the options (the letters and keys of a later column go on).
  final int startIndex;

  static const _letterBox = 56.0;
  static const _barHeight = 40.0;
  static const _rowGap = 20.0;

  /// The letter's column: the framed letter and the gap after it.
  static const letterColumn = _letterBox + 20;

  /// On a phone the count goes under its bar and rows keep their size (the area scrolls): beside each other the option
  /// would break inside words, and shrunk to fit it could not be read.
  static bool _phone(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

  /// About how tall one row is at the current text scale (above the bar a one-line label or a picture when
  /// any option has one, and the correct-answer mark). Only used to choose the number of columns; layout does the rest.
  static double rowHeight(BuildContext context, List<ActivityOption> options, {required bool showCorrect, required bool showVotes}) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleLarge;
    final line = (style?.fontSize ?? 18) * MediaQuery.textScalerOf(context).scale(1) * (style?.height ?? 1.35);
    var labelRow = 0.0;
    for (var i = 0; i < options.length; i++) {
      final o = options[i];
      final isOther = o.id == VoteBars.otherId;
      final hasLabel = isOther || (optionText(o.label, i) ?? '').isNotEmpty;
      final correct = showCorrect && o.isCorrect == true;
      final own = (o.mediaFileId != null ? 96.0 : (hasLabel ? line : 0.0)) + (correct ? math.max(28, line) + 4 : 0);
      labelRow = math.max(labelRow, own);
    }
    return math.max(_letterBox, showVotes ? (labelRow > 0 ? labelRow + 8 : 0) + _barHeight : labelRow) + _rowGap;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    // A table, so the counts share one right-aligned column and every bar gets the same track length.
    return Table(
      key: const ValueKey('vote-bars'),
      columnWidths: {
        0: const FixedColumnWidth(letterColumn),
        1: const FlexColumnWidth(),
        if (showVotes && !_phone(context)) 2: const IntrinsicColumnWidth(),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [for (var i = 0; i < options.length; i++) _row(context, i, startIndex + i, l10n, theme, c)],
    );
  }

  /// Row [i] of [options]; [at] is its position among all the options.
  TableRow _row(BuildContext context, int i, int at, AppLocalizations l10n, ThemeData theme, AppColors c) {
    final o = options[i];
    final n = counts[o.id] ?? 0;
    final pct = answered == 0 ? 0 : (n / answered * 100).clamp(0, 100).round();
    final correct = showCorrect && o.isCorrect == true;
    final dimmed = showCorrect && !correct;
    final isOther = o.id == VoteBars.otherId;
    final letter = isOther ? '…' : optionLetter(at);
    final label = isOther ? o.label : (optionText(o.label, at) ?? '');
    final hasLabel = label.isNotEmpty;
    final phone = _phone(context);
    final count = Text(
      l10n.liveVotes(n, pct),
      key: ValueKey('bar-count-$at'),
      softWrap: false,
      textAlign: TextAlign.end,
      style: theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: dimmed ? c.muted : c.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    const gap = EdgeInsets.only(bottom: _rowGap);
    return TableRow(
      children: [
        Padding(
          key: ValueKey('bar-$at'),
          padding: gap,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: _letterBox,
              height: _letterBox,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: correct ? c.success : null,
                border: Border.all(color: correct ? c.success : (dimmed ? c.rule : c.ink), width: 2),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                letter,
                textScaler: TextScaler.noScaling,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: correct ? c.paper : (dimmed ? c.muted : c.ink),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: gap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Above the option, so its text keeps the whole width.
              if (correct) ...[
                Row(
                  key: ValueKey('correct-$at'),
                  children: [
                    Icon(AppIcons.circleCheck, color: c.success, size: 28),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        l10n.liveCorrectAnswer,
                        style: theme.textTheme.titleMedium?.copyWith(color: c.success, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
              if (hasLabel || o.mediaFileId != null) ...[
                Row(
                  children: [
                    if (hasLabel)
                      Flexible(
                        child: MathText(label, style: theme.textTheme.titleLarge?.copyWith(color: dimmed ? c.muted : c.ink)),
                      ),
                    if (o.mediaFileId != null) ...[
                      if (hasLabel) const SizedBox(width: 12),
                      ProjectorMedia(fileId: o.mediaFileId!, maxHeight: 96, maxWidth: 220),
                    ],
                  ],
                ),
                if (showVotes) const SizedBox(height: 8),
              ],
              if (showVotes)
                SizedBox(
                  key: ValueKey('bar-track-$at'),
                  height: _barHeight,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: VoteDots(
                      key: ValueKey('bar-dots-$at'),
                      count: n,
                      most: most,
                      color: dimmed ? c.lineStrong : c.ink,
                      maxDot: 28,
                      maxHeight: _barHeight,
                    ),
                  ),
                ),
              if (showVotes && phone) ...[const SizedBox(height: 4), count],
            ],
          ),
        ),
        if (showVotes && !phone) Padding(padding: gap.add(const EdgeInsetsDirectional.only(start: 20)), child: count),
      ],
    );
  }
}

const _wallCap = 60;

/// Open answers as cards (T-LIVE-10). A name appears only when the server sent one.
class _AnswerWall extends StatelessWidget {
  const _AnswerWall({required this.entries});
  final List<ResponseEntry> entries;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    if (entries.isEmpty) {
      final c = context.appColors;
      // Projector-size, with a pointer on how to take part: the room should never face an empty black screen.
      return Padding(
        key: const ValueKey('wall-empty'),
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.liveProjectorWaiting, style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            Text(l10n.liveProjectorWaitingHint, style: theme.textTheme.headlineSmall?.copyWith(color: c.muted)),
          ],
        ),
      );
    }
    // A big class would put hundreds of cards in one eager Wrap on every update: the projector shows the latest
    // [_wallCap]; the console and the review list hold the rest.
    final shown = entries.length > _wallCap ? entries.sublist(entries.length - _wallCap) : entries;
    return Wrap(
      key: const ValueKey('answer-wall'),
      spacing: 16,
      runSpacing: 16,
      children: [
        if (shown.length < entries.length)
          Text(l10n.liveWallLatest(shown.length, entries.length), key: const ValueKey('wall-capped'), style: theme.textTheme.titleMedium),
        for (final e in shown)
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 480),
            child: UCard(
              key: ValueKey('wall-${e.id}'),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (e.answer.isImage) ...[
                    MediaImage(fileId: e.answer.fileId!, url: e.answer.fileUrl, expired: e.answer.fileExpired, height: 200),
                    if (e.answer.note != null && e.answer.note!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(e.answer.note!, style: theme.textTheme.titleMedium),
                    ],
                  ] else
                    Text(e.answer.text ?? '', style: theme.textTheme.titleLarge),
                  if ((e.groupName ?? e.displayName) != null) ...[
                    const SizedBox(height: 8),
                    Text([?e.groupName, ?e.displayName].join(' · '), key: ValueKey('wall-name-${e.id}'), style: theme.textTheme.bodyMedium),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A neutral screen where the bars would be: a few words, large, readable from the back of the room.
class ProjectorStage extends StatelessWidget {
  const ProjectorStage({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text(title, style: theme.textTheme.displayMedium)],
        ),
      ),
    );
  }
}
