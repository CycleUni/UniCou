import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import '../question_types/hotspot_view.dart';
import '../question_types/ordering_results.dart';
import 'activity_actions.dart';
import 'other_texts.dart';
import 'vote_bars.dart';

/// T-LIVE-11 review page (`/courses/{cid}/activities/{aid}/review`): settled results of one run from D1 — who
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
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(r == null ? l10n.liveReview : '${l10n.liveReview} · ${r.activity.title}'),
      actions: [
        UIconButton(
          key: const ValueKey('review-export'),
          tooltip: l10n.liveExport,
          onPressed: () => showActivityExport(context, courseId: widget.courseId, activityId: widget.activityId),
          icon: AppIcons.download,
        ),
      ],
      body: _error != null
          ? ErrorView(error: _error!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : r == null
          ? const ULoading()
          : _ReviewBody(
              review: r,
              // Item analysis reads the current run once it has ended.
              onAnalysis: r.runNo == r.currentRunNo && r.activity.status == 'closed' && r.activity.items.isNotEmpty
                  ? () => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/item-analysis')
                  : null,
              onRun: (n) {
                setState(() => _runNo = n);
                _load();
              },
            ),
    );
  }
}

class _ReviewBody extends StatelessWidget {
  const _ReviewBody({required this.review, required this.onRun, this.onAnalysis});
  final ActivityReview review;
  final VoidCallback? onAnalysis;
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
        constraints: const BoxConstraints(maxWidth: PageColumn.wide),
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
                  SizedBox(
                    width: 180,
                    child: USelect<int>(
                      key: const ValueKey('review-run'),
                      value: r.runNo,
                      dense: true,
                      options: [for (var n = r.currentRunNo; n >= 1; n--) USelectOption(n, l10n.liveRunNo(n))],
                      onChanged: (n) {
                        if (n != r.runNo) onRun(n);
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              group ? l10n.liveAnsweredGroupsOf(r.respondentCount, roster) : l10n.liveAnsweredOf(r.respondentCount, roster),
              key: const ValueKey('review-respondents'),
              style: theme.textTheme.titleLarge,
            ),
            if (onAnalysis != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: UButton.secondary(
                  key: const ValueKey('review-item-analysis'),
                  onPressed: onAnalysis,
                  icon: AppIcons.searchCheck,
                  label: Text(l10n.itemAnalysisTitle),
                ),
              ),
            ],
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
                          Expanded(child: UProgressBar(value: maxBucket == 0 ? 0 : d.count / maxBucket, height: 14)),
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
            for (var i = 0; i < a.items.length; i++) ...[
              ?PartHeading.above(a.items, i),
              _ReviewItem(
                key: ValueKey('review-item-$i'),
                index: a.isSet ? i : null,
                item: a.items[i],
                stats: r.stats?.item(a.items[i].id),
                // T-QST-13: the answer list holds the current run only.
                activityId: r.runNo == r.currentRunNo ? a.id : null,
              ),
            ],
            const SizedBox(height: 12),
            if (r.students == null)
              Text(l10n.reviewAnonymous, key: const ValueKey('review-anonymous'))
            else if (group && r.groups != null) ...[
              Text(l10n.reviewByGroup, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              for (final g in r.groups!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: UObjectRow(
                    key: ValueKey('review-group-${g.id}'),
                    dense: true,
                    leading: Icon(g.answered ? AppIcons.circleCheck : AppIcons.circle),
                    title: Text(g.name),
                    subtitle: Text(
                      [
                        for (final s in r.students!)
                          if (s.groupId == g.id) s.displayName,
                      ].join(', '),
                    ),
                    trailing: Text(_score(l10n, g.answered, g.answeredItems, g.correctItems, r)),
                  ),
                ),
            ] else ...[
              Text(l10n.reviewByStudent, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              for (final s in r.students!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: UObjectRow(
                    key: ValueKey('review-student-${s.userId}'),
                    dense: true,
                    leading: Icon(s.answered ? AppIcons.circleCheck : AppIcons.circle),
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
  const _ReviewItem({super.key, required this.index, required this.item, required this.stats, this.activityId});
  final int? index;
  final ActivityItem item;
  final ItemStats? stats;

  /// Set when the "Other" texts of this run can be loaded (T-QST-13).
  final String? activityId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = stats;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UObjectCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [if (index != null) l10n.actItemNo(index! + 1), actTypeLabel(l10n, item.type)].join(' · '),
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            MathText(item.prompt, style: theme.textTheme.titleMedium),
            if (item.mediaFileId != null && !item.isHotspot) ...[
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: MediaImage(fileId: item.mediaFileId!),
              ),
            ],
            const SizedBox(height: 8),
            if (item.isHotspot && item.mediaFileId != null)
              HotspotImage(fileId: item.mediaFileId!, regions: item.hotspot?.regions ?? const [], points: s?.points ?? const [])
            else if (item.isOrdering && item.ordering != null && s?.ordering != null)
              OrderingDiagnosisView(spec: item.ordering!, diagnosis: s!.ordering!)
            else if (item.isChoice) ...[
              VoteBars(
                options: item.options,
                counts: s?.optionCounts ?? const {},
                answered: s?.answeredCount ?? 0,
                showCorrect: true,
                otherCount: item.allowOther ? (s?.otherCount ?? 0) : null,
              ),
              if (item.allowOther && activityId != null && (s?.otherCount ?? 0) > 0)
                _ReviewOtherTexts(activityId: activityId!, itemId: item.id ?? ''),
            ] else
              Text(l10n.liveTextAnswers(s?.answeredCount ?? 0)),
            if (s?.correctCount != null && s!.answeredCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.liveCorrectRate(s.correctCount!, (s.correctCount! * 100 / s.answeredCount).round())),
              ),
          ],
        ),
      ),
    );
  }
}

/// T-QST-13: the "Other" texts of a settled single choice (texts only, D-05).
class _ReviewOtherTexts extends ConsumerStatefulWidget {
  const _ReviewOtherTexts({required this.activityId, required this.itemId});
  final String activityId;
  final String itemId;

  @override
  ConsumerState<_ReviewOtherTexts> createState() => _ReviewOtherTextsState();
}

class _ReviewOtherTextsState extends ConsumerState<_ReviewOtherTexts> {
  List<String>? _texts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // Every page of the item (a large class has more than one), so the list matches the "Other" count.
      final texts = await loadOtherTexts(ref.read(activitiesRepositoryProvider), widget.activityId, widget.itemId);
      if (!mounted) return;
      setState(() => _texts = texts);
    } on Object {
      if (mounted) setState(() => _texts = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = _texts;
    if (texts == null || texts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OtherAnswers(texts: texts),
    );
  }
}
