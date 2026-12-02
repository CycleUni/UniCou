import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';

/// Space between home sections.
const homeSectionGap = 24.0;

/// Widest the two-column home gets (centred beyond that).
const homeMaxWidth = 1100.0;

/// Widest the single-column home gets on medium and wider windows.
const homeSingleColumnMaxWidth = 720.0;

/// Scrollable page body with the home margins: 16 on compact, 24 above, centred at [maxWidth].
class HomeFrame extends StatelessWidget {
  const HomeFrame({super.key, required this.children, this.maxWidth});
  final List<Widget> children;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final gutter = size.isCompact ? 16.0 : 24.0;
    final limit = maxWidth ?? (size.isCompact ? double.infinity : homeSingleColumnMaxWidth);
    return LayoutBuilder(
      builder: (context, c) {
        final side = math.max(gutter, (c.maxWidth - limit) / 2);
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, 16, side, 32),
          children: children,
        );
      },
    );
  }
}

/// Section title: serif heading with the short accent underline ([SectionHeading]), an optional count
/// (muted, tabular) and trailing actions on the right.
class HomeSectionHeader extends StatelessWidget {
  const HomeSectionHeader({super.key, this.icon, required this.title, this.count, this.trailing = const []});

  /// Kept for call-site compatibility; the paper style has no icon in section titles.
  final IconData? icon;
  final String title;
  final int? count;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final action = (count == null && trailing.isEmpty)
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count != null)
                Semantics(
                  label: l10n.homeSectionCount(count!),
                  excludeSemantics: true,
                  child: Text('$count', style: theme.textTheme.labelLarge?.copyWith(color: context.appColors.muted)),
                ),
              ...trailing,
            ],
          );
    return SectionHeading(title, action: action, padding: const EdgeInsets.only(bottom: 10));
  }
}

/// List rows between 1px rules (no card, no fill): a line above, between and below every row.
class HomeListCard extends StatelessWidget {
  const HomeListCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const RuleDivider(strong: true),
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const RuleDivider(), children[i]],
      const RuleDivider(),
    ],
  );
}

/// Shown instead of every section when nothing is open, due, new or scheduled today.
class HomeAllClear extends StatelessWidget {
  const HomeAllClear({super.key, required this.onOpenTimetable});
  final VoidCallback onOpenTimetable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final l10n = AppLocalizations.of(context);
    return Padding(
      key: const ValueKey('home-all-clear'),
      // The page already leaves homeSectionGap under the header, as above the first section title when
      // there are classes; no extra space on top.
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // No rule of its own: the header's rule right above already closes the top (two would stack).
          Text(l10n.homeAllClearTitle, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(l10n.homeAllClearBody, style: theme.textTheme.bodyLarge?.copyWith(color: c.inkSoft)),
          ),
          const SizedBox(height: 20),
          UButton.secondary(onPressed: onOpenTimetable, icon: AppIcons.calendarDays, label: Text(l10n.homeOpenTimetable)),
        ],
      ),
    );
  }
}

/// Loading placeholder shaped like the page: header, a live card, a timeline and a list.
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    Widget block({double? width, double height = 16, double radius = 2}) => Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: width == null ? null : 1,
      child: Container(
        width: width ?? double.infinity,
        height: height,
        decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(radius)),
      ),
    );
    Widget title() => Padding(padding: const EdgeInsets.only(bottom: 12), child: block(width: 120, height: 20));
    Widget timelineRow() => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          block(width: 48, height: 32),
          const SizedBox(width: 24),
          Expanded(child: block(height: 64, radius: 2)),
        ],
      ),
    );
    final left = [title(), block(height: 132, radius: 2), const SizedBox(height: homeSectionGap), title(), timelineRow(), timelineRow()];
    final right = [title(), block(height: 168, radius: 2)];
    final header = [
      block(width: 96, height: 14),
      const SizedBox(height: 10),
      block(width: 200, height: 28),
      const SizedBox(height: 10),
      block(width: 240, height: 16),
      const SizedBox(height: homeSectionGap),
    ];
    final two = WindowSize.of(context).showsTwoPanes;
    return ExcludeSemantics(
      child: HomeFrame(
        key: const ValueKey('home-skeleton'),
        maxWidth: two ? homeMaxWidth : null,
        children: [
          ...header,
          if (two)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: left),
                ),
                const SizedBox(width: homeSectionGap),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: right),
                ),
              ],
            )
          else ...[
            ...left,
            const SizedBox(height: homeSectionGap),
            ...right,
          ],
        ],
      ),
    );
  }
}

/// A tappable cover on Home (a live item, the class in progress): card ground in a rounded
/// [AppRadius.cover] frame, the frame turning accent while hovered, focused or pressed. [frame] fixes the
/// frame's colour (the class in progress keeps its brick frame).
class HomeCoverCard extends StatelessWidget {
  const HomeCoverCard({super.key, required this.onTap, required this.child, this.frame, this.frameWidth});
  final VoidCallback onTap;
  final Widget child;
  final Color? frame;
  final double? frameWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final radius = BorderRadius.circular(AppRadius.cover);
    return UTappable(
      onTap: onTap,
      builder: (context, s) {
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: frame ?? (active ? c.accent : c.lineStrong), width: frameWidth ?? context.ruleWidth),
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: ColoredBox(color: c.card, child: child),
          ),
        );
      },
    );
  }
}
