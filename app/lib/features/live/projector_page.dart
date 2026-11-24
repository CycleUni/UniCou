import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/countdown.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/media_image.dart';
import 'vote_bars.dart';

/// T-LIVE-09 projector: large type, high contrast, the question, countdown, answered count and either
/// the vote chart (choice) or the answer wall (T-LIVE-10, text). Names stay hidden unless the teacher
/// turned on "show names" (D-21) — the server leaves them out of the `projector` view otherwise.
class ProjectorPage extends ConsumerStatefulWidget {
  const ProjectorPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ProjectorPage> createState() => _ProjectorPageState();
}

class _ProjectorPageState extends ConsumerState<ProjectorPage> {
  Activity? _activity;
  ActivityStats? _stats;
  List<ResponseEntry> _wall = const [];
  bool _loadingWall = false;
  bool _wallDirty = false;
  LiveController? _live;

  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.setView('projector');
    });
    _refresh();
  }

  @override
  void dispose() {
    // Back to the console view (no projector-only pushes while nobody projects).
    _live?.setView('console');
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final a = await _repo.get(widget.activityId);
      final s = await _repo.stats(widget.activityId);
      if (!mounted) return;
      setState(() {
        _activity = a;
        _stats = s;
      });
      if (!(a.item?.isChoice ?? true)) await _loadWall();
    } on Object {
      // The projector keeps what it has; the next live change refreshes.
    }
  }

  Future<void> _loadWall() async {
    if (_loadingWall) {
      _wallDirty = true;
      return;
    }
    _loadingWall = true;
    try {
      do {
        _wallDirty = false;
        final page = await _repo.responses(widget.activityId, view: 'projector');
        if (!mounted) return;
        setState(() => _wall = page.items);
      } while (_wallDirty && mounted);
    } on Object {
      // Keep the wall.
    } finally {
      _loadingWall = false;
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
      if (next.showNames != prev?.showNames || prev?.answeredCount != next.answeredCount) {
        if (!(a.item?.isChoice ?? true)) _loadWall();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[widget.activityId]), _onLive);
    final a = _activity;
    final liveAct = live.activities[widget.activityId];
    final stats = liveAct?.stats != null ? ActivityStats.fromJson(liveAct!.stats!) : _stats;
    final phase = liveAct?.phase ?? a?.status ?? 'open';
    final item = a?.item;
    final itemStats = stats?.item(item?.id);
    final endsAt = liveAct?.endsAt ?? a?.endsAt;
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                key: const ValueKey('projector-close'),
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              title: Text(a?.title ?? ''),
              actions: [
                if (phase == 'open' && endsAt != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: Countdown(
                        key: ValueKey('cd-$endsAt'),
                        endsAt: endsAt,
                        offsetMs: live.offsetMs,
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                  )
                else if (phase != 'open')
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(child: Text(actStatusLabel(l10n, phase), key: const ValueKey('projector-phase'))),
                  ),
              ],
            ),
            body: item == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      Text(item.prompt, key: const ValueKey('projector-prompt'), style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 16),
                      Text(
                        stats == null
                            ? l10n.liveAnsweredCount(itemStats?.answeredCount ?? 0)
                            : (a?.isGroup ?? false)
                            ? l10n.liveAnsweredGroupsOf(stats.answeredCount, stats.rosterCount)
                            : l10n.liveAnsweredOf(stats.answeredCount, stats.rosterCount),
                        key: const ValueKey('projector-answered'),
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 24),
                      if (item.isChoice)
                        VoteBars(
                          options: item.options,
                          counts: itemStats?.optionCounts ?? const {},
                          answered: itemStats?.answeredCount ?? 0,
                          showCorrect: a!.revealed,
                          barHeight: 48,
                        )
                      else
                        _AnswerWall(entries: _wall),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

/// Open answers as cards (T-LIVE-10). A name appears only when the server sent one.
class _AnswerWall extends StatelessWidget {
  const _AnswerWall({required this.entries});
  final List<ResponseEntry> entries;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    if (entries.isEmpty) return Text(l10n.liveNoResponses, key: const ValueKey('wall-empty'));
    return Wrap(
      key: const ValueKey('answer-wall'),
      spacing: 16,
      runSpacing: 16,
      children: [
        for (final e in entries)
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 480),
            child: Card(
              key: ValueKey('wall-${e.id}'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (e.answer.isImage) ...[
                      MediaImage(fileId: e.answer.fileId!, url: e.answer.fileUrl, height: 200),
                      if (e.answer.note != null && e.answer.note!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(e.answer.note!, style: theme.textTheme.titleMedium),
                      ],
                    ] else
                      Text(e.answer.text ?? '', style: theme.textTheme.titleLarge),
                    if ((e.groupName ?? e.displayName) != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        [?e.groupName, ?e.displayName].join(' · '),
                        key: ValueKey('wall-name-${e.id}'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
