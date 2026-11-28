import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/media_image.dart';
import 'activity_actions.dart';
import 'vote_bars.dart';

/// T-LIVE-11 檢討頁 (`/courses/{cid}/activities/{aid}/review`): settled results of one run from D1 — who
/// answered, the score distribution, every item's distribution with the key, and per-student (or per-group)
/// results for named activities. Earlier runs (before a reset) stay selectable. Export is one tap away.
class ActivityReviewPage extends ConsumerStatefulWidget {
  const ActivityReviewPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ActivityReviewPage> createState() => _ActivityReviewPageState();
}

class _ActivityReviewPageState extends ConsumerState<ActivityReviewPage> {
  ActivityReview? _review;
  Object? _error;
  int? _runNo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await ref.read(activitiesRepositoryProvider).review(widget.activityId, runNo: _runNo);
      if (mounted) setState(() => _review = r);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final r = _review;
    return Scaffold(
      appBar: AppBar(
        title: Text(r == null ? l10n.liveReview : '${l10n.liveReview} · ${r.activity.title}'),
        actions: [
          IconButton(
            key: const ValueKey('review-export'),
            tooltip: l10n.liveExport,
            onPressed: () => showActivityExport(context, courseId: widget.courseId, activityId: widget.activityId),
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
      ),
      body: _error != null
          ? ErrorView(error: _error!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : r == null
          ? const Center(child: CircularProgressIndicator())
          : _ReviewBody(
              review: r,
              onRun: (n) {
                setState(() => _runNo = n);
                _load();
              },
            ),
    );
  }
}

class _ReviewBody extends StatelessWidget {
  const _ReviewBody({required this.review, required this.onRun});
  final ActivityReview review;
  final ValueChanged<int> onRun;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = review;
    final a = r.activity;
    final group = a.isGroup;
    final roster = group ? (r.groupCount ?? 0) : r.rosterCount;
    final maxBucket = r.scoreDistribution.fold<int>(0, (m, d) => d.count > m ? d.count : m);
    final groupNames = {for (final g in r.groups ?? const <ReviewGroup>[]) g.id: g.name};
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PaperTag(actKindLabel(l10n, a)),
                if (a.anonymous) PaperTag(l10n.actAnonymousShort),
                if (r.currentRunNo > 1)
                  DropdownButton<int>(
                    key: const ValueKey('review-run'),
                    value: r.runNo,
                    items: [for (var n = r.currentRunNo; n >= 1; n--) DropdownMenuItem(value: n, child: Text(l10n.liveRunNo(n)))],
                    onChanged: (n) {
                      if (n != null && n != r.runNo) onRun(n);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              group ? l10n.liveAnsweredGroupsOf(r.respondentCount, roster) : l10n.liveAnsweredOf(r.respondentCount, roster),
              key: const ValueKey('review-respondents'),
              style: theme.textTheme.titleLarge,
            ),
            if (r.keyedItemCount > 0) ...[
              const SizedBox(height: 24),
              Text(l10n.reviewScoreDistribution, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Column(
                key: const ValueKey('score-distribution'),
                children: [
                  for (final d in r.scoreDistribution)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(width: 96, child: Text(l10n.reviewCorrectItems(d.correct, r.keyedItemCount))),
                          Expanded(
                            child: LinearProgressIndicator(
                              value: maxBucket == 0 ? 0 : d.count / maxBucket,
                              minHeight: 14,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            child: Text(
                              group ? l10n.reviewGroups(d.count) : l10n.reviewPeople(d.count),
                              key: ValueKey('score-${d.correct}'),
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            for (var i = 0; i < a.items.length; i++)
              _ReviewItem(
                key: ValueKey('review-item-$i'),
                index: a.isSet ? i : null,
                item: a.items[i],
                stats: r.stats?.item(a.items[i].id),
              ),
            const Divider(height: 32),
            if (r.students == null)
              Text(l10n.reviewAnonymous, key: const ValueKey('review-anonymous'))
            else if (group && r.groups != null) ...[
              Text(l10n.reviewByGroup, style: theme.textTheme.titleMedium),
              for (final g in r.groups!)
                ListTile(
                  key: ValueKey('review-group-${g.id}'),
                  leading: Icon(g.answered ? Icons.check_circle : Icons.radio_button_unchecked),
                  title: Text(g.name),
                  subtitle: Text(
                    [
                      for (final s in r.students!)
                        if (s.groupId == g.id) s.displayName,
                    ].join('、'),
                  ),
                  trailing: Text(_score(l10n, g.answered, g.answeredItems, g.correctItems, r)),
                ),
            ] else ...[
              Text(l10n.reviewByStudent, style: theme.textTheme.titleMedium),
              for (final s in r.students!)
                ListTile(
                  key: ValueKey('review-student-${s.userId}'),
                  dense: true,
                  leading: Icon(s.answered ? Icons.check_circle : Icons.radio_button_unchecked),
                  title: Text(s.displayName),
                  subtitle: Text(
                    [
                      if (s.seatNo != null) l10n.drawSeat(s.seatNo!),
                      if (s.studentNo != null) s.studentNo!,
                      if (s.groupId != null && groupNames[s.groupId] != null) groupNames[s.groupId]!,
                    ].join(' · '),
                  ),
                  trailing: Text(_score(l10n, s.answered, s.answeredItems, s.correctItems, r)),
                ),
            ],
          ],
        ),
      ),
    );
  }

  static String _score(AppLocalizations l10n, bool answered, int answeredItems, int? correct, ActivityReview r) {
    if (!answered) return l10n.reviewNotAnswered;
    if (correct != null) return l10n.reviewCorrectItems(correct, r.keyedItemCount);
    return r.itemCount > 1 ? l10n.reviewAnsweredItems(answeredItems, r.itemCount) : l10n.liveAnswered;
  }
}

class _ReviewItem extends StatelessWidget {
  const _ReviewItem({super.key, required this.index, required this.item, required this.stats});
  final int? index;
  final ActivityItem item;
  final ItemStats? stats;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = stats;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [if (index != null) l10n.actItemNo(index! + 1), actTypeLabel(l10n, item.type)].join(' · '),
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          Text(item.prompt, style: theme.textTheme.titleMedium),
          if (item.mediaFileId != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaImage(fileId: item.mediaFileId!),
            ),
          ],
          const SizedBox(height: 8),
          if (item.isChoice)
            VoteBars(options: item.options, counts: s?.optionCounts ?? const {}, answered: s?.answeredCount ?? 0, showCorrect: true)
          else
            Text(l10n.liveTextAnswers(s?.answeredCount ?? 0)),
          if (s?.correctCount != null && s!.answeredCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l10n.liveCorrectRate(s.correctCount!, (s.correctCount! * 100 / s.answeredCount).round())),
            ),
        ],
      ),
    );
  }
}
