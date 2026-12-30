import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_page_nav.dart';
import 'item_analysis.dart';

/// Item health check (`/courses/{cid}/activities/{aid}/item-analysis`, SDD §22.35): which questions of a finished activity
/// need a second look, and why, in plain words. Staff only; it shows the answer key, so there is no way here from
/// the projector. Every state is said in text and an icon, never by colour alone.
class ItemAnalysisPage extends ConsumerStatefulWidget {
  const ItemAnalysisPage({super.key, required this.activityId});
  final String activityId;

  @override
  ConsumerState<ItemAnalysisPage> createState() => _ItemAnalysisPageState();
}

class _ItemAnalysisPageState extends ConsumerState<ItemAnalysisPage> {
  bool _flaggedOnly = false;
  final _open = <String>{};

  void _reload() => ref.invalidate(itemAnalysisProvider(widget.activityId));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(itemAnalysisProvider(widget.activityId));
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(l10n.itemAnalysisTitle),
      actions: [UIconButton(key: const ValueKey('analysis-refresh'), tooltip: l10n.reload, onPressed: _reload, icon: AppIcons.refreshCw)],
      onRefresh: () => ref.refresh(itemAnalysisProvider(widget.activityId).future),
      body: value.isLoading
          ? const ULoading()
          : value.hasError
          ? _error(l10n, value.error!)
          : _body(l10n, value.requireValue),
    );
  }

  /// The three 409 answers are states of the activity, not failures.
  Widget _error(AppLocalizations l10n, Object error) {
    final notReady = switch (error is AppError ? error.code : null) {
      'live.errStillOpen' => (AppIcons.timer, l10n.itemAnalysisStillOpen),
      'live.errSettling' => (AppIcons.hourglass, l10n.itemAnalysisSettling),
      'live.errNotClosed' => (AppIcons.circleDashed, l10n.itemAnalysisNotClosed),
      _ => null,
    };
    if (notReady == null) return ErrorView(error: error, describe: ErrorCodeMapper.describe, onRetry: _reload);
    return UFitScroll(
      padding: EdgeInsets.zero,
      child: EmptyView(
        key: const ValueKey('analysis-not-ready'),
        icon: notReady.$1,
        message: notReady.$2,
        action: UButton.secondary(onPressed: _reload, icon: AppIcons.refreshCw, label: Text(l10n.reload)),
      ),
    );
  }

  Widget _body(AppLocalizations l10n, ItemAnalysis a) {
    final theme = Theme.of(context);
    if (a.items.isEmpty) return EmptyView(message: l10n.itemAnalysisNoItems);
    final flagged = a.items.where((i) => i.flags.isNotEmpty).length;
    final tooFew = a.items.where((i) => i.status == ItemStatus.insufficientData).length;
    final judged = a.items.any((i) => i.status == ItemStatus.ok);
    final shown = [
      for (final i in a.byPriority)
        if (!_flaggedOnly || i.flags.isNotEmpty) i,
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: PageColumn.wide),
        child: ListView(
          padding: const EdgeInsets.all(16).clearOfBottom(context),
          children: [
            Text(
              flagged > 0
                  ? l10n.itemAnalysisToCheck(flagged, a.items.length)
                  : judged
                  ? l10n.itemAnalysisAllFine
                  : l10n.itemAnalysisCannotJudge,
              key: const ValueKey('analysis-summary'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              [l10n.itemAnalysisBasis(a.respondentCount), if (tooFew > 0) l10n.itemAnalysisTooFewItems(tooFew)].join(' '),
              style: theme.textTheme.bodyMedium,
            ),
            if (flagged > 0 && flagged < a.items.length) ...[
              const SizedBox(height: 8),
              USwitchRow(
                key: const ValueKey('analysis-filter-flagged'),
                padding: EdgeInsets.zero,
                title: Text(l10n.itemAnalysisFilterFlagged(flagged)),
                value: _flaggedOnly,
                onChanged: (v) => setState(() => _flaggedOnly = v),
              ),
            ],
            if (a.misconceptionStatus != MisconceptionStatus.none)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _MisconceptionCard(analysis: a),
              ),
            for (final item in shown)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _ItemCard(
                  key: ValueKey('analysis-item-${item.itemId}'),
                  item: item,
                  analysis: a,
                  open: _open.contains(item.itemId),
                  onToggle: () => setState(() => _open.contains(item.itemId) ? _open.remove(item.itemId) : _open.add(item.itemId)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _pct(double share) => '${(share * 100).round()}%';

(String, String) _flagText(AppLocalizations l10n, ItemFlag f) => switch (f) {
  ItemFlag.possibleMiskey => (l10n.itemFlagMiskey, l10n.itemFlagMiskeyWhy),
  ItemFlag.negativeDiscrimination => (l10n.itemFlagNegative, l10n.itemFlagNegativeWhy),
  ItemFlag.tooHard => (l10n.itemFlagTooHard, l10n.itemFlagTooHardWhy),
  ItemFlag.lowDiscrimination => (l10n.itemFlagLow, l10n.itemFlagLowWhy),
  ItemFlag.unusedDistractor => (l10n.itemFlagUnused, l10n.itemFlagUnusedWhy),
  ItemFlag.tooEasy => (l10n.itemFlagTooEasy, l10n.itemFlagTooEasyWhy),
};

String _optionFlagText(AppLocalizations l10n, OptionFlag f) => switch (f) {
  OptionFlag.possibleMiskey => l10n.itemOptionMiskey,
  OptionFlag.attractsStrong => l10n.itemOptionAttractsStrong,
  OptionFlag.unusedDistractor => l10n.itemOptionUnused,
};

/// An icon next to wrapping text.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.icon, required this.child, this.color});
  final IconData icon;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(child: child),
      ],
    ),
  );
}

/// Most listed at once.
const _topMisconceptions = 3;

/// Misconception distribution (SDD §22.41.1): the three misunderstandings most students showed, and where.
class _MisconceptionCard extends StatelessWidget {
  const _MisconceptionCard({required this.analysis});
  final ItemAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final numbers = {for (final i in analysis.items) i.itemId: i.number};
    final top = analysis.misconceptions.take(_topMisconceptions).toList();
    return UObjectCard(
      key: const ValueKey('analysis-misconceptions'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.misconTitle, style: theme.textTheme.titleMedium),
          if (analysis.misconceptionStatus == MisconceptionStatus.insufficientData)
            _Line(icon: AppIcons.info, child: Text(l10n.misconTooFew(analysis.minRespondents)))
          else if (top.isEmpty)
            _Line(icon: AppIcons.info, child: Text(l10n.misconNobody)),
          for (var k = 0; k < top.length; k++)
            Padding(
              key: ValueKey('analysis-misconception-$k'),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${k + 1}. ${top[k].label}', style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  UProgressBar(value: top[k].share, height: 8),
                  const SizedBox(height: 2),
                  Text(l10n.misconShare(top[k].count, _pct(top[k].share), top[k].respondentCount)),
                  Text(
                    l10n.misconWhere(
                      ([for (final id in top[k].itemIds) ?numbers[id]]..sort()).map(l10n.actItemNo).join(l10n.listSeparator),
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({super.key, required this.item, required this.analysis, required this.open, required this.onToggle});
  final AnalysedItem item;
  final ItemAnalysis analysis;
  final bool open;
  final VoidCallback onToggle;

  Widget _wrongAdvice(AppLocalizations l10n, ThemeData theme, WrongPattern pattern) {
    final top = pattern.isConcentrated ? item.options.where((o) => o.optionId == pattern.optionId).firstOrNull : null;
    return _Line(
      key: ValueKey('analysis-wrong-${item.itemId}'),
      icon: AppIcons.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            pattern.isConcentrated ? l10n.wrongConcentrated : l10n.wrongScattered,
            style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(pattern.isConcentrated ? l10n.wrongConcentratedWhy(_pct(pattern.topShare!), top?.label ?? '') : l10n.wrongScatteredWhy),
          if (top?.misconception case final m?) Text(l10n.itemOptionMisconception(m)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final caution = context.appColors.caution;
    final i = item;
    final enough = i.respondentCount >= analysis.minRespondents;
    final noComparison = switch (i.discriminationUnavailable) {
      'too_few_respondents' => l10n.itemNoCompareRespondents(analysis.minForDiscrimination, i.respondentCount),
      'too_few_items' => l10n.itemNoCompareItems(analysis.minItems),
      'no_spread' => l10n.itemNoCompareSpread,
      _ => null,
    };
    final hasDetail = enough && (i.options.isNotEmpty || i.discrimination != null);
    return UObjectCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${l10n.actItemNo(i.number)} · ${actTypeLabel(l10n, i.type)}', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          MathText(i.prompt, style: theme.textTheme.titleMedium),
          if (i.correctRate != null) ...[
            const SizedBox(height: 4),
            Text(l10n.itemCorrectRate(_pct(i.correctRate!), i.respondentCount, i.correctCount ?? 0)),
          ],
          for (final f in i.flags)
            _Line(
              key: ValueKey('analysis-flag-${i.itemId}-${f.wire}'),
              icon: AppIcons.circleAlert,
              color: caution,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_flagText(l10n, f).$1, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(_flagText(l10n, f).$2),
                ],
              ),
            ),
          if (i.wrongPattern case final pattern?) _wrongAdvice(l10n, theme, pattern),
          if (i.status == ItemStatus.ok && i.flags.isEmpty && i.wrongPattern == null)
            _Line(icon: AppIcons.circleCheck, child: Text(l10n.itemNoProblem)),
          if (i.status == ItemStatus.insufficientData)
            _Line(icon: AppIcons.info, child: Text(l10n.itemInsufficient(analysis.minRespondents, i.respondentCount))),
          if (i.status == ItemStatus.notScored) ...[
            _Line(icon: AppIcons.info, child: Text(l10n.itemNotScored)),
            if (!enough) _Line(icon: AppIcons.info, child: Text(l10n.itemDistributionHidden(analysis.minRespondents, i.respondentCount))),
          ],
          if (i.status == ItemStatus.ok && noComparison != null) _Line(icon: AppIcons.info, child: Text(noComparison)),
          if (hasDetail) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                expanded: open,
                child: UButton.quiet(
                  key: ValueKey('analysis-toggle-${i.itemId}'),
                  onPressed: onToggle,
                  icon: open ? AppIcons.chevronUp : AppIcons.chevronDown,
                  label: Text(open ? l10n.itemHideDetail : l10n.itemShowDetail),
                ),
              ),
            ),
            if (open) _Detail(item: i),
          ],
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.item});
  final AnalysedItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final i = item;
    final d = i.discrimination;
    final points = d == null ? 0 : (d.abs() * 100).round();
    return Column(
      key: ValueKey('analysis-detail-${i.itemId}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (i.groupSize != null) ...[
          const SizedBox(height: 4),
          Text(l10n.itemGroupsExplained(i.groupSize!), style: theme.textTheme.bodyMedium),
        ],
        if (d != null) ...[
          const SizedBox(height: 4),
          Text(
            points == 0
                ? l10n.itemGroupsSame
                : d > 0
                ? l10n.itemGroupsUpperHigher(points)
                : l10n.itemGroupsUpperLower(points),
          ),
        ],
        if (i.type == 'multi') ...[const SizedBox(height: 4), Text(l10n.itemMultiShares, style: theme.textTheme.bodyMedium)],
        for (var n = 0; n < i.options.length; n++) _Option(option: i.options[n], number: n + 1),
        if ((i.blankCount ?? 0) > 0) ...[const SizedBox(height: 8), Text(l10n.itemBlank(i.blankCount!))],
        if ((i.otherCount ?? 0) > 0) ...[const SizedBox(height: 8), Text(l10n.itemOther(i.otherCount!))],
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.option, required this.number});
  final AnalysedOption option;
  final int number;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final o = option;
    final share = o.share ?? 0;
    return Padding(
      key: ValueKey('analysis-option-${o.optionId}'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MathText(o.label.isEmpty ? l10n.itemOptionNumber(number) : o.label, style: theme.textTheme.bodyLarge),
          if (o.isCorrect)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: PaperTag(l10n.itemCorrectOption, variant: PaperTagVariant.success, icon: AppIcons.check),
            ),
          const SizedBox(height: 4),
          UProgressBar(value: share, height: 8, color: o.isCorrect ? context.appColors.success : null),
          const SizedBox(height: 2),
          Text(l10n.itemOptionShare(_pct(share), o.count ?? 0)),
          if (!o.isCorrect && o.misconception != null) Text(l10n.itemOptionMisconception(o.misconception!)),
          if (o.upperShare != null && o.lowerShare != null) Text(l10n.itemOptionGroups(_pct(o.upperShare!), _pct(o.lowerShare!))),
          for (final f in o.flags)
            _Line(icon: AppIcons.circleAlert, color: context.appColors.caution, child: Text(_optionFlagText(l10n, f))),
        ],
      ),
    );
  }
}
