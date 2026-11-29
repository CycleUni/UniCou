import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/paper/paper.dart';
import 'home_labels.dart';
import 'home_models.dart';

/// Top of the home page: date small, a big "Today" title, a time-of-day greeting with the user's name and a
/// one-line summary of the day (left out when there is nothing to count). Announced as the page title for screen readers.
class HomeHeader extends ConsumerWidget {
  const HomeHeader({super.key, required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final now = taipeiTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs);
    final auth = ref.watch(authStateProvider);
    final name = auth is SignedIn ? auth.displayName : '';
    return Semantics(
      key: const ValueKey('home-header'),
      header: true,
      namesRoute: true,
      label: l10n.homeTitle,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // The logo stands in for the app name; the page itself is announced by the header's label.
              const ExcludeSemantics(child: UniCouMark(key: ValueKey('home-logo'), size: 22)),
              const SizedBox(width: 8),
              Text('·', style: theme.textTheme.labelMedium?.copyWith(color: c.muted)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  homeDateLine(l10n, now),
                  key: const ValueKey('home-date'),
                  style: theme.textTheme.labelMedium?.copyWith(color: c.muted, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(l10n.homeHeadline, style: theme.textTheme.displaySmall),
          const SizedBox(height: 6),
          Text(
            homeGreetingLine(l10n, now, name),
            key: const ValueKey('home-greeting'),
            style: theme.textTheme.bodyLarge?.copyWith(color: c.ink),
          ),
          if (homeSummaryLine(l10n, summary) case final line when line.isNotEmpty)
            Text(
              line,
              key: const ValueKey('home-summary'),
              style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
            ),
          const SizedBox(height: 14),
          const RuleDivider(strong: true),
        ],
      ),
    );
  }
}
