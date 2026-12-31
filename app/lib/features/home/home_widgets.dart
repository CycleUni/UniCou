import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_form_dialog.dart';
import '../courses/courses_repository.dart';

/// Space between home sections.
const homeSectionGap = 24.0;

/// Scrollable page body with the home margins: 16 on compact, 24 above, centred at [maxWidth].
class HomeFrame extends StatelessWidget {
  const HomeFrame({super.key, required this.children, this.two = false});
  final List<Widget> children;

  /// Two columns of sections, which may use the whole of a wide window; one is no wider than a form.
  final bool two;

  @override
  Widget build(BuildContext context) {
    // Under the title of the other pages: a tablet's column keeps a wider margin.
    final gutter = switch (WindowSize.of(context)) {
      WindowSize.compact || WindowSize.large => 16.0,
      _ => 24.0,
    };
    return PageInsets(
      width: two ? PageWidth.columns : PageWidth.form,
      padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 32).clearOfBottom(context),
      builder: (context, padding) => ListView(physics: const AlwaysScrollableScrollPhysics(), padding: padding, children: children),
    );
  }
}

/// Section title: serif heading with the short accent underline ([SectionHeading]), an optional count
/// (muted, tabular) and trailing actions on the right.
class HomeSectionHeader extends StatelessWidget {
  const HomeSectionHeader({super.key, required this.title, this.count, this.trailing = const []});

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

/// A stack of rounded object cards ([UObjectCard] rows) on the 12 px list rhythm; no ruled lines.
class HomeListCard extends StatelessWidget {
  const HomeListCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: AppSpacing.md), children[i]],
    ],
  );
}

/// "Nothing needs doing": only the server knows, so over a copy of Home the page shows the same buttons without it.
enum HomeClaim {
  said,

  /// The answer is on its way: a block as high as the words, so nothing moves if it says them.
  awaited,

  /// The server cannot be reached: left out.
  unknown,
}

/// Shown instead of every section when nothing is open, due, new or scheduled today.
/// D16: it also carries the join-by-code entry — for a new student this empty page is the whole app,
/// and joining a course must not require finding the course list first. Accounts that may not join
/// (a global TA) do not see it.
class HomeAllClear extends ConsumerWidget {
  const HomeAllClear({super.key, required this.onOpenTimetable, this.claim = HomeClaim.said});

  /// Null: the page has a button to the timetable already.
  final VoidCallback? onOpenTimetable;
  final HomeClaim claim;

  Future<void> _createCourse(BuildContext context, WidgetRef ref) async {
    final created = await showCourseFormDialog(context);
    if (created == null || !context.mounted) return;
    ref.invalidate(coursesProvider);
    context.go(Routes.courseSetup(created.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authStateProvider);
    // Like joining, whatever courses there are: looking at the course list here would ask the server for it.
    final canCreate = me is SignedIn && me.canCreateCourses;
    final canJoin = me is SignedIn && me.canJoinCourses;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Padding(
      key: ValueKey(claim == HomeClaim.said ? 'home-all-clear' : 'home-actions'),
      // The page already leaves homeSectionGap under the header, as above the first section title when
      // there are classes; no extra space on top.
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // No rule of its own: the header's rule right above already closes the top (two would stack).
          if (claim == HomeClaim.said) Text(l10n.homeAllClearTitle, style: theme.textTheme.headlineSmall),
          if (claim == HomeClaim.awaited) _TitlePlace(l10n.homeAllClearTitle, style: theme.textTheme.headlineSmall),
          if (claim != HomeClaim.unknown) const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canCreate)
                UButton(
                  key: const ValueKey('home-create-course'),
                  onPressed: () => _createCourse(context, ref),
                  icon: AppIcons.plus,
                  label: Text(l10n.courseCreate),
                ),
              if (canJoin)
                canCreate
                    ? UButton.secondary(
                        key: const ValueKey('home-join-course'),
                        onPressed: () => context.go(Routes.joinCourse),
                        icon: AppIcons.keyRound,
                        label: Text(l10n.courseJoin),
                      )
                    : UButton(
                        key: const ValueKey('home-join-course'),
                        onPressed: () => context.go(Routes.joinCourse),
                        icon: AppIcons.keyRound,
                        label: Text(l10n.courseJoin),
                      ),
              if (onOpenTimetable != null)
                UButton.secondary(onPressed: onOpenTimetable, icon: AppIcons.calendarDays, label: Text(l10n.homeOpenTimetable)),
            ],
          ),
        ],
      ),
    );
  }
}

/// A skeleton block in the place [title] will take, at any width and text size.
class _TitlePlace extends StatelessWidget {
  const _TitlePlace(this.title, {required this.style});
  final String title;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    key: const ValueKey('home-all-clear-unknown'),
    builder: (context, constraints) {
      final text = TextPainter(
        text: TextSpan(
          text: title,
          style: DefaultTextStyle.of(context).style
              .merge(style)
              .merge(MediaQuery.boldTextOf(context) ? const TextStyle(fontWeight: FontWeight.bold) : null),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final height = text.height;
      text.dispose();
      return ExcludeSemantics(
        child: SizedBox(height: height, child: _skeletonBlock(context)(width: 160, height: 20)),
      );
    },
  );
}

Widget Function({double? width, double height, double radius}) _skeletonBlock(BuildContext context) {
  final c = context.appColors;
  return ({double? width, double height = 16, double radius = 2}) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: width == null ? null : 1,
    child: Container(
      width: width ?? double.infinity,
      height: height,
      decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(radius)),
    ),
  );
}

/// Loading placeholder shaped like the page: header, a live card, a timeline and a list.
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final block = _skeletonBlock(context);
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
        two: two,
        children: [
          ...header,
          HomeSkeletonSections(two: two),
        ],
      ),
    );
  }
}

/// The part of [HomeSkeleton] under the header.
class HomeSkeletonSections extends StatelessWidget {
  const HomeSkeletonSections({super.key, required this.two});
  final bool two;

  @override
  Widget build(BuildContext context) {
    final block = _skeletonBlock(context);
    Widget title() => Padding(padding: const EdgeInsets.only(bottom: 12), child: block(width: 120, height: 20));
    Widget timelineRow() => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: block(height: 64, radius: AppRadius.object),
    );
    final left = [
      title(),
      block(height: 132, radius: AppRadius.object),
      const SizedBox(height: homeSectionGap),
      title(),
      timelineRow(),
      timelineRow(),
    ];
    final right = [title(), block(height: 168, radius: AppRadius.object)];
    return ExcludeSemantics(
      key: const ValueKey('home-skeleton-sections'),
      child: two
          ? Row(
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
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...left,
                const SizedBox(height: homeSectionGap),
                ...right,
              ],
            ),
    );
  }
}

/// A tappable cover on Home (a live item, the class in progress): the shared rounded object card
/// ([UObjectCard]).
class HomeCoverCard extends StatelessWidget {
  const HomeCoverCard({super.key, required this.onTap, required this.child, this.padding = EdgeInsets.zero});
  final VoidCallback onTap;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => UObjectCard(onTap: onTap, padding: padding, child: child);
}
