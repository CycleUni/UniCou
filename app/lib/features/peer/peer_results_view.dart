import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import 'peer_models.dart';

/// Name of a result row: the group (inter), or member · group (intra). With [anonymousIndex] set a member
/// is only "Member n" (the room sees the projector, so no personal name goes on it).
String peerTargetName(AppLocalizations l10n, PeerTargetResult t, {int? anonymousIndex}) {
  if (t.targetType != 'user') return t.groupName;
  final who = anonymousIndex != null ? l10n.peerProjectorMember(anonymousIndex + 1) : (t.displayName ?? l10n.peerUnknownMember);
  return [who, if (t.groupName.isNotEmpty) t.groupName].join(' · ');
}

/// Highest possible total: the sum of the rated criteria's max scores.
int peerMaxTotal(List<PeerCriterion> criteria) => criteria.where((c) => c.ratingEnabled).fold(0, (s, c) => s + c.maxScore);

/// T-PEER-04 results: ranking by total (sum of criterion averages), per-criterion averages and
/// distribution, and the comments (reviewer names unless anonymous / hidden). [large] is the
/// projector layout: ranking only, big type, no personal names unless [showPersonalNames] says so.
class PeerResultsView extends StatelessWidget {
  const PeerResultsView({super.key, required this.results, this.large = false, this.inline = false, this.showPersonalNames});

  final PeerResults results;
  final bool large;

  /// Member names in an intra-group ranking. Defaults to off on the projector ([large]), on elsewhere.
  final bool? showPersonalNames;

  /// Part of an outer scroll view instead of scrolling itself.
  final bool inline;

  Widget _rankBadge(BuildContext context, int? rank) {
    final scheme = Theme.of(context).colorScheme;
    final top = rank != null && rank <= 3;
    // A square numeral cell (framed in accent for the top three), not a round avatar.
    final c = context.appColors;
    final side = large ? 56.0 : 36.0;
    return Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: top ? c.accent : c.lineStrong, width: top ? 2 * context.ruleWidth : context.ruleWidth),
        borderRadius: BorderRadius.circular(AppRadius.tag),
      ),
      child: Text(
        rank == null ? '–' : '$rank',
        style: AppTypography.numeralStyle(large ? 24 : 15, top ? c.accent : scheme.onSurfaceVariant, height: 1.2),
      ),
    );
  }

  Widget _distribution(BuildContext context, PeerCriterionResult r) {
    final scheme = Theme.of(context).colorScheme;
    final max = r.distribution.fold<int>(0, (m, v) => v > m ? v : m);
    if (max == 0) return const SizedBox.shrink();
    return SizedBox(
      height: 28,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var k = 0; k < r.distribution.length; k++)
            Expanded(
              child: UTooltip(
                message: '${k + 1}: ${r.distribution[k]}',
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  height: r.distribution[k] == 0 ? 2 : 28 * r.distribution[k] / max,
                  color: r.distribution[k] == 0 ? scheme.outlineVariant : scheme.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _details(BuildContext context, PeerTargetResult t) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final names = {for (final c in results.criteria) c.id: c.name};
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in results.criteria)
            if (c.ratingEnabled)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.peerCriterionAvg(c.name, formatPeerScore(t.criterion(c.id)?.avg), c.maxScore, t.criterion(c.id)?.count ?? 0),
                      key: ValueKey('peer-avg-${t.key}-${c.id}'),
                    ),
                    if (t.criterion(c.id) case final r?) _distribution(context, r),
                  ],
                ),
              ),
          Text(l10n.peerComments, style: theme.textTheme.labelLarge),
          if (t.comments.isEmpty)
            Text(l10n.peerNoComments, style: theme.textTheme.bodyMedium)
          else
            for (final m in t.comments)
              URow(
                dense: true,
                padding: EdgeInsets.zero,
                leading: const Icon(AppIcons.messageCircle),
                title: Text(m.comment),
                subtitle: Text(
                  [?names[m.criterionId], m.reviewerName ?? l10n.liveAnonymousRespondent, clockTime(m.submittedAt)].join(' · '),
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final maxTotal = peerMaxTotal(results.criteria);
    if (results.targets.isEmpty || (large && results.targets.every((t) => t.reviewerCount == 0))) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(l10n.peerNoResults, key: const ValueKey('peer-no-results'), style: large ? theme.textTheme.headlineSmall : null),
        ),
      );
    }
    final names = showPersonalNames ?? !large;
    Widget row(PeerTargetResult t, int i) {
      final label = peerTargetName(l10n, t, anonymousIndex: names ? null : i);
      final total = Text(
        l10n.peerTotalOf(formatPeerScore(t.totalAvg), maxTotal),
        key: ValueKey('peer-total-${t.key}'),
        style: large ? theme.textTheme.headlineMedium : theme.textTheme.titleMedium,
      );
      final subtitle = Text(t.totalAvg == null ? l10n.peerUnrated : l10n.peerReviewers(t.reviewerCount));
      if (large) {
        // Not a URow: on a narrow (upright) screen the name takes what is left and the total scales down to its
        // share instead of overflowing.
        return Padding(
          key: ValueKey('peer-result-${t.key}'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              _rankBadge(context, t.rank),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.headlineSmall),
                    DefaultTextStyle.merge(
                      style: theme.textTheme.titleMedium?.copyWith(color: context.appColors.muted),
                      child: subtitle,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: total),
              ),
            ],
          ),
        );
      }
      // The expander's trailing slot holds its chevron, so the total sits at the end of the title line.
      // One ranked target per object card; the criteria and comments stay grouped inside it.
      return UObjectCard(
        key: ValueKey('peer-result-${t.key}'),
        child: UExpander(
          leading: _rankBadge(context, t.rank),
          title: Row(
            children: [
              Expanded(child: Text(label)),
              const SizedBox(width: 12),
              total,
            ],
          ),
          subtitle: subtitle,
          children: [_details(context, t)],
        ),
      );
    }

    final rows = [for (var i = 0; i < results.targets.length; i++) row(results.targets[i], i)];
    if (large) {
      return inline
          ? Column(key: const ValueKey('peer-results'), crossAxisAlignment: CrossAxisAlignment.stretch, children: rows)
          : ListView(key: const ValueKey('peer-results'), children: rows);
    }
    final spaced = [
      for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: 12), rows[i]],
    ];
    return inline
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(key: const ValueKey('peer-results'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced),
          )
        : ListView(key: const ValueKey('peer-results'), padding: const EdgeInsets.all(16), children: spaced);
  }
}
