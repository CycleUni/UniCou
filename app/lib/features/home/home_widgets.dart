import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';

/// Corner radius of every home card.
const homeRadius = 16.0;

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

/// Section title (titleMedium) with an optional count and trailing actions.
class HomeSectionHeader extends StatelessWidget {
  const HomeSectionHeader({super.key, required this.icon, required this.title, this.count, this.trailing = const []});
  final IconData icon;
  final String title;
  final int? count;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: trailing.isEmpty ? 12 : 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 8),
                    Semantics(
                      label: l10n.homeSectionCount(count!),
                      excludeSemantics: true,
                      child: HomePill(
                        text: '$count',
                        background: theme.colorScheme.secondaryContainer,
                        foreground: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ...trailing,
          ],
        ),
      ),
    );
  }
}

/// Small rounded label (counts, 上課中 / 下一堂, unread totals).
class HomePill extends StatelessWidget {
  const HomePill({super.key, required this.text, required this.background, required this.foreground, this.icon});
  final String text;
  final Color background;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: foreground), const SizedBox(width: 4)],
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: foreground, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// A rounded surface holding list rows separated by inset dividers.
class HomeListCard extends StatelessWidget {
  const HomeListCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(homeRadius)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 16, endIndent: 16, color: scheme.outlineVariant.withValues(alpha: 0.6)),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Shown instead of every section when nothing is open, due, new or scheduled today.
class HomeAllClear extends StatelessWidget {
  const HomeAllClear({super.key, required this.onOpenTimetable});
  final VoidCallback onOpenTimetable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    Widget bubble(double size, Color bg, Color fg, IconData icon, double iconSize) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Icon(icon, size: iconSize, color: fg),
    );
    return Padding(
      key: const ValueKey('home-all-clear'),
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          ExcludeSemantics(
            child: SizedBox(
              width: 168,
              height: 136,
              child: Stack(
                children: [
                  Center(child: bubble(112, scheme.primaryContainer, scheme.onPrimaryContainer, Icons.wb_sunny_outlined, 56)),
                  Positioned(
                    right: 8,
                    top: 4,
                    child: bubble(44, scheme.tertiaryContainer, scheme.onTertiaryContainer, Icons.check_rounded, 24),
                  ),
                  Positioned(
                    left: 8,
                    bottom: 6,
                    child: bubble(40, scheme.secondaryContainer, scheme.onSecondaryContainer, Icons.menu_book_outlined, 20),
                  ),
                  Positioned(
                    left: 28,
                    top: 14,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(color: scheme.tertiary.withValues(alpha: 0.5), shape: BoxShape.circle),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            l10n.homeAllClearTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              l10n.homeAllClearBody,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.tonalIcon(
            onPressed: onOpenTimetable,
            icon: const Icon(Icons.calendar_view_week_outlined),
            label: Text(l10n.homeOpenTimetable),
          ),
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
    final scheme = Theme.of(context).colorScheme;
    Widget block({double? width, double height = 16, double radius = 8}) => Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: width == null ? null : 1,
      child: Container(
        width: width ?? double.infinity,
        height: height,
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(radius)),
      ),
    );
    Widget title() => Padding(padding: const EdgeInsets.only(bottom: 12), child: block(width: 120, height: 20));
    Widget timelineRow() => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          block(width: 48, height: 32),
          const SizedBox(width: 24),
          Expanded(child: block(height: 64, radius: homeRadius)),
        ],
      ),
    );
    final left = [
      title(),
      block(height: 132, radius: homeRadius),
      const SizedBox(height: homeSectionGap),
      title(),
      timelineRow(),
      timelineRow(),
    ];
    final right = [title(), block(height: 168, radius: homeRadius)];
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
