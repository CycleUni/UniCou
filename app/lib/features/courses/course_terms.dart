import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/api_client.dart' show noRetry;
import '../../core/time/region_terms.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'courses_repository.dart';

export '../../core/time/region_terms.dart' show RegionTerms, Term;

/// GET /courses/terms: every preset calendar, and the one a new course of this teacher starts in (their last pick,
/// else their school's, else Taiwan's).
class TermChoices {
  const TermChoices({required this.region, required this.regions});

  factory TermChoices.fromJson(Map<String, dynamic> j) => TermChoices(
    region: j['region'] as String,
    regions: [for (final r in j['regions'] as List<dynamic>) RegionTerms.fromJson(r as Map<String, dynamic>)],
  );

  final String region;
  final List<RegionTerms> regions;

  /// [id]'s calendar, or the default one for an unknown or missing id.
  RegionTerms of(String? id) => regions.where((r) => r.id == id).firstOrNull ?? regions.firstWhere((r) => r.id == region);
}

final termChoicesProvider = FutureProvider.autoDispose<TermChoices>(
  (ref) => ref.watch(coursesRepositoryProvider).termChoices(),
  retry: noRetry,
);

/// The region's name; an id this app doesn't know is shown as is.
String regionName(AppLocalizations l10n, String id) => switch (id) {
  'tw' => l10n.courseRegionTw,
  'hk' => l10n.courseRegionHk,
  'cn' => l10n.courseRegionCn,
  'jp' => l10n.courseRegionJp,
  'kr' => l10n.courseRegionKr,
  'us' => l10n.courseRegionUs,
  'au' => l10n.courseRegionAu,
  'uk' => l10n.courseRegionUk,
  _ => id,
};

/// The course's term calendar and term (SDD §22.62). A new course starts in the teacher's region and its current
/// term; a course of the next term is on the timetable's next term until that term begins, which the helper says.
/// [showTerm] false leaves the calendar alone: the region whose days hand-picked dates are (SDD §22.71).
/// [ownRegion]/[own] are the course's saved values when editing; [showRegion] false keeps the calendar fixed (copying
/// a course keeps the source's). Picking another region moves the term to that region's current one.
class CourseTermFields extends ConsumerWidget {
  const CourseTermFields({
    super.key,
    required this.region,
    required this.semester,
    required this.onChanged,
    this.ownRegion,
    this.own,
    this.showRegion = true,
    this.showTerm = true,
    this.regionError,
    this.error,
  });

  /// null = the default ([ownRegion], else the teacher's).
  final String? region;

  /// null = the default ([own], else the region's current term).
  final String? semester;

  /// (region, semester); region stays null until a calendar is picked, so the server's default is kept. Null = disabled.
  final void Function(String? region, String semester)? onChanged;
  final String? ownRegion;
  final String? own;
  final bool showRegion;
  final bool showTerm;
  final String? regionError;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final async = ref.watch(termChoicesProvider);
    final choices = async.value;
    if (choices == null) {
      final failed = async.hasError && !async.isLoading;
      final retry = failed
          ? Wrap(
              key: const ValueKey('course-terms-failed'),
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(l10n.courseTermsLoadFailed, style: Theme.of(context).textTheme.bodyMedium),
                UButton.quiet(
                  key: const ValueKey('course-terms-retry'),
                  onPressed: () => ref.invalidate(termChoicesProvider),
                  label: Text(l10n.retry),
                ),
              ],
            )
          : null;
      if (!showTerm) return retry ?? const SizedBox.shrink();
      // Loading (or failed): a disabled field, so the form keeps its shape; saving then lets the server pick.
      final field = USelect<String>(
        key: const ValueKey('course-semester'),
        label: l10n.courseFieldSemester,
        options: [if (own != null) USelectOption(own!, own!)],
        value: own,
        onChanged: null,
        error: error,
      );
      return retry == null
          ? field
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [field, retry]);
    }
    final regionId = region ?? ownRegion ?? choices.region;
    final terms = choices.of(regionId);
    final sameRegion = regionId == (ownRegion ?? choices.region);
    final ownHere = sameRegion ? own : null;
    final selected = semester ?? ownHere ?? terms.current.code;
    String label(String t) => t == terms.current.code
        ? l10n.courseTermCurrent(t)
        : t == terms.next.code
        ? l10n.courseTermNext(t)
        : t;
    final change = onChanged;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showRegion)
          USelect<String>(
            key: const ValueKey('course-region'),
            label: l10n.courseFieldRegion,
            options: [
              for (final r in choices.regions) USelectOption(r.id, l10n.courseRegionOption(regionName(l10n, r.id), r.current.code)),
            ],
            value: terms.id,
            onChanged: change == null ? null : (id) => change(id, choices.of(id).current.code),
            error: regionError,
            helper: showTerm ? null : l10n.courseRegionDateHint,
          ),
        if (showTerm)
          USelect<String>(
            key: const ValueKey('course-semester'),
            label: l10n.courseFieldSemester,
            options: [for (final t in terms.choicesFor(ownHere)) USelectOption(t, label(t))],
            value: selected,
            onChanged: change == null ? null : (t) => change(region, t),
            error: error,
            helper: selected == terms.next.code ? l10n.courseTermNextHint : null,
          ),
      ],
    );
  }
}
