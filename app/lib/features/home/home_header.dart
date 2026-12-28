import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/user_menu.dart';
import '../notifications/notification_bell.dart';
import '../scan/scan_page.dart';
import '../study/study_home_card.dart';
import 'home_labels.dart';
import 'home_models.dart';

/// Top of the home page, two lines (D20): the logo, the date and the time-of-day greeting share
/// the small first line on the left, with the notification bell, the scan button and the account button pinned to the
/// right end on phone and desktop alike — and the big "Today" title carries the one-line summary of the day
/// beside it (left out when there is nothing to count) and, at its end, the arrow of a folded review card, so what is open now reaches the first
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
    final now = deviceTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs);
    final scan = ScanButton.shown(ref);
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

              // Logo, gaps, the dot, the bell, the scan button and the account button are fixed; the date keeps its
              // measured width and the greeting gets what is left, capped at 180 (left out when
              // that is next to nothing). A long name therefore drops out of the greeting alone — it
              // never squeezes the date or pushes the buttons, which the Spacer pins right.
              final fixed = 22 + 8 + textWidth('·', dateStyle) + 8 + 12 + 2 + (scan ? 3 : 2) * context.ui.minTarget;
              final dateWidth = textWidth(dateText, dateStyle);
              final dateShown = dateWidth.clamp(0.0, (constraints.maxWidth - fixed).clamp(0.0, double.infinity));
              final room = constraints.maxWidth - fixed - dateShown - 12;
              final greetingMax = room < 40 ? 0.0 : room.clamp(0.0, 180.0);
              // Half a name reads worse than none: where the name does not fit, the greeting stands alone.
              final full = homeGreetingLine(l10n, now, name);
              final greeting = textWidth(full, greetingStyle) <= greetingMax ? full : homeGreetingLine(l10n, now, '');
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
                  // Beside the date on the left, at its own width up to the cap above.
                  if (greetingMax > 0) ...[
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: greetingMax),
                      child: Text(
                        greeting,
                        key: const ValueKey('home-greeting'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: greetingStyle,
                      ),
                    ),
                  ],
                  const Spacer(),
                  const SizedBox(width: 12),
                  // The bell's unread dot is an overlay, so the line never moves when it comes or goes.
                  const NotificationBell(),
                  const ScanButton(),
                  const AccountButton(compact: true),
                ],
              );
            },
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Wrap(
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
              ),
              const StudyUnfoldButton(),
            ],
          ),
          const SizedBox(height: 10),
          const RuleDivider(strong: true),
        ],
      ),
    );
  }
}
