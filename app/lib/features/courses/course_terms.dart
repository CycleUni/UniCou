import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'courses_repository.dart';

/// One term of a region's calendar (SDD §22.62). [code] is written the region's own way ("115-1", "Fall 2026",
/// "2026 S1") and shown as is; [startsAt]/[endsAt] are epoch ms.
class Term {
  const Term({required this.code, required this.startsAt, required this.endsAt});

  factory Term.fromJson(Map<String, dynamic> j) =>
      Term(code: j['code'] as String, startsAt: (j['starts_at'] as num).toInt(), endsAt: (j['ends_at'] as num).toInt());

  final String code;
  final int startsAt;
  final int endsAt;
}

/// A preset term calendar: the terms a course may be put in now, the current one (the default) or the next.
class RegionTerms {
  const RegionTerms({required this.id, required this.current, required this.next});

  factory RegionTerms.fromJson(Map<String, dynamic> j) => RegionTerms(
    id: j['id'] as String,
    current: Term.fromJson(j['current'] as Map<String, dynamic>),
    next: Term.fromJson(j['next'] as Map<String, dynamic>),
  );

  final String id;
  final Term current;
  final Term next;

  /// The choices for a course whose term is [own] (null for a new one): current and next, and [own] first when it
  /// is neither (an earlier term, or a school's own term string), so saving the course as it is keeps it.
  List<String> choicesFor(String? own) => [
    if (own != null && own.isNotEmpty && own != current.code && own != next.code) own,
    current.code,
    next.code,
  ];
}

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

final termChoicesProvider = FutureProvider.autoDispose<TermChoices>((ref) => ref.watch(coursesRepositoryProvider).termChoices());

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
/// term; a course of the next term stays off the timetable until that term begins, which the helper says.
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
  final String? regionError;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final choices = ref.watch(termChoicesProvider).value;
    if (choices == null) {
      // Loading (or failed): a disabled field, so the form keeps its shape; saving then lets the server pick.
      return USelect<String>(
        key: const ValueKey('course-semester'),
        label: l10n.courseFieldSemester,
        options: [if (own != null) USelectOption(own!, own!)],
        value: own,
        onChanged: null,
        error: error,
      );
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
          ),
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
