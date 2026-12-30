import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activity_page_nav.dart';

/// `GET /activities/{aid}/answer-patterns` (SDD §22.55): papers of a finished exam worth a second look.
class AnswerPatterns {
  AnswerPatterns.fromJson(Map<String, dynamic> j)
    : enough = j['status'] == 'ok',
      paperCount = (j['paper_count'] as num).toInt(),
      minPapers = (j['min_papers'] as num).toInt(),
      students = [for (final s in j['students'] as List<dynamic>) PatternStudent.fromJson(Map<String, dynamic>.from(s as Map))];
  final bool enough;
  final int paperCount;
  final int minPapers;
  final List<PatternStudent> students;
}

class PatternStudent {
  PatternStudent.fromJson(Map<String, dynamic> j)
    : userId = j['user_id'] as String,
      displayName = j['display_name'] as String,
      seatNo = (j['seat_no'] as num?)?.toInt(),
      reasons = [for (final r in j['reasons'] as List<dynamic>) Map<String, dynamic>.from(r as Map)];
  final String userId;
  final String displayName;
  final int? seatNo;
  final List<Map<String, dynamic>> reasons;
}

final answerPatternsProvider = FutureProvider.autoDispose.family<AnswerPatterns, String>((ref, aid) {
  final api = ref.watch(apiClientProvider);
  return apiCall(() async {
    final res = await api.dio.get<Map<String, dynamic>>('/activities/$aid/answer-patterns');
    return AnswerPatterns.fromJson(res.data!);
  });
}, retry: noRetry);

/// The reason in plain words, with its numbers; null for a rule this version does not know.
(String, String)? _reasonText(AppLocalizations l10n, Map<String, dynamic> r) {
  int n(String k) => (r[k] as num).toInt();
  String s(String k) => (r[k] as num).toString().replaceFirst(RegExp(r'\.0$'), '');
  return switch (r['code']) {
    'fast' => (l10n.patternFast, l10n.patternFastWhy(s('seconds_per_item'), s('class_median_seconds_per_item'), n('scored'), n('correct'))),
    'same_position' => (l10n.patternSamePosition, l10n.patternSamePositionWhy(n('run_length'), n('position'), n('correct_in_run'))),
    'reversed_difficulty' => (
      l10n.patternReversed,
      l10n.patternReversedWhy(n('easy_count'), n('easy_correct'), n('hard_count'), n('hard_correct')),
    ),
    _ => null,
  };
}

/// Answers worth reviewing (`/courses/{cid}/activities/{aid}/answer-patterns`, SDD §22.55). Staff only; a hint for a teacher,
/// never a verdict, and it changes no score.
class AnswerPatternsPage extends ConsumerWidget {
  const AnswerPatternsPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final value = ref.watch(answerPatternsProvider(activityId));
    void reload() => ref.invalidate(answerPatternsProvider(activityId));
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(l10n.patternsTitle),
      actions: [UIconButton(key: const ValueKey('patterns-refresh'), tooltip: l10n.reload, onPressed: reload, icon: AppIcons.refreshCw)],
      onRefresh: () => ref.refresh(answerPatternsProvider(activityId).future),
      body: value.isLoading
          ? const ULoading()
          : value.hasError
          ? ErrorView(error: value.error!, describe: ErrorCodeMapper.describe, onRetry: reload)
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: PageColumn.wide),
                child: ListView(
                  padding: const EdgeInsets.all(16).clearOfBottom(context),
                  children: [
                    UObjectCard(
                      key: const ValueKey('patterns-notice'),
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(AppIcons.info, size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(l10n.patternsNotice)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    ..._results(context, l10n, theme, value.requireValue),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _results(BuildContext context, AppLocalizations l10n, ThemeData theme, AnswerPatterns p) {
    if (!p.enough) return [EmptyView(key: const ValueKey('patterns-too-few'), message: l10n.patternsTooFew(p.minPapers))];
    if (p.students.isEmpty) return [EmptyView(key: const ValueKey('patterns-none'), message: l10n.patternsNone(p.paperCount))];
    return [
      Text(l10n.patternsCount(p.students.length, p.paperCount), style: theme.textTheme.titleLarge),
      for (final s in p.students)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: UObjectCard(
            key: ValueKey('patterns-student-${s.userId}'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text([if (s.seatNo != null) l10n.drawSeat(s.seatNo!), s.displayName].join(' · '), style: theme.textTheme.titleMedium),
                for (final r in s.reasons)
                  if (_reasonText(l10n, r) case (final title, final why))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.labelLarge),
                          Text(why),
                        ],
                      ),
                    ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: UButton.secondary(
                    key: ValueKey('patterns-paper-${s.userId}'),
                    onPressed: () => context.push('/courses/$courseId/activities/$activityId/grading?user=${s.userId}'),
                    label: Text(l10n.patternsOpenPaper),
                  ),
                ),
              ],
            ),
          ),
        ),
    ];
  }
}
