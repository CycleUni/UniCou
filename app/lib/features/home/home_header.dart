import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/paper/paper.dart';
import '../notifications/notification_bell.dart';
import 'home_labels.dart';
import 'home_models.dart';

/// Top of the home page, two lines (D20): the logo, the date and the time-of-day greeting share
/// the small first line on the left, with only the notification bell pinned to the right end on
/// phone and desktop alike — and the big "Today" title carries the one-line summary of the day
/// beside it (left out when there is nothing to count), so what is open now reaches the first
/// screen on a phone. Announced as the page title
/// for screen readers.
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
          LayoutBuilder(
            builder: (context, constraints) {
              final dateStyle = theme.textTheme.labelMedium?.copyWith(color: c.muted, fontWeight: FontWeight.w500);
              final greetingStyle = theme.textTheme.labelMedium?.copyWith(color: c.ink, fontWeight: FontWeight.w500);
              final dateText = homeDateLine(l10n, now);
              double textWidth(String text, TextStyle? style) {
                final painter = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1,
                )..layout();
                final width = painter.width;
                painter.dispose();
                return width;
              }

              // Logo, gaps, the dot and the bell's touch target (56 at most) are fixed; the date
              // keeps its measured width and the greeting gets what is left, capped at 180. A long
              // name therefore truncates in the greeting alone — it never squeezes the date or
              // pushes the bell — and the Spacer, the only flexible child, pins the bell right.
              final fixed = 22 + 8 + textWidth('·', dateStyle) + 8 + 12 + 12 + 56 + 2;
              final dateWidth = textWidth(dateText, dateStyle);
              final dateShown = dateWidth.clamp(0.0, (constraints.maxWidth - fixed - 48).clamp(0.0, double.infinity));
              final greetingMax = (constraints.maxWidth - fixed - dateShown).clamp(0.0, 180.0);
              return Row(
                children: [
                  // The logo stands in for the app name; the page itself is announced by the header's label.
                  const ExcludeSemantics(child: UniCouMark(key: ValueKey('home-logo'), size: 22)),
                  const SizedBox(width: 8),
                  Text('·', style: dateStyle),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: dateShown),
                    child: Text(dateText, key: const ValueKey('home-date'), maxLines: 1, overflow: TextOverflow.ellipsis, style: dateStyle),
                  ),
                  const SizedBox(width: 12),
                  // Beside the date on the left, at its own width up to the cap above.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: greetingMax),
                    child: Text(
                      homeGreetingLine(l10n, now, name),
                      key: const ValueKey('home-greeting'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: greetingStyle,
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(width: 12),
                  // The bell alone sits at the right end of the line; its unread dot is an
                  // overlay, so the line never moves when the dot comes or goes.
                  const NotificationBell(),
                ],
              );
            },
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.homeHeadline, style: theme.textTheme.displaySmall),
              if (homeSummaryLine(l10n, summary) case final line when line.isNotEmpty)
                Text(
                  line,
                  key: const ValueKey('home-summary'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                ),
            ],
          ),
          const SizedBox(height: 10),
          const RuleDivider(strong: true),
        ],
      ),
    );
  }
}
