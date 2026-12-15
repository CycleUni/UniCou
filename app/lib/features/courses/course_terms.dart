import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Course terms (SDD §22.62): "115-1" is the first semester of ROC academic year 115 (August 2026 – January 2027),
/// "115-2" the second (February – July 2027), in Asia/Taipei. The backend (services/courses/terms.ts) checks the
/// same rule; a teacher puts a course in the current term (the default) or the next one.
class CourseTerms {
  const CourseTerms(this.current, this.next);

  /// The terms a course may be put in at [nowMs].
  factory CourseTerms.at(int nowMs) {
    final t = taipeiTime(nowMs);
    final int academicStart;
    final int semester;
    if (t.month >= 8) {
      academicStart = t.year;
      semester = 1;
    } else if (t.month == 1) {
      academicStart = t.year - 1;
      semester = 1;
    } else {
      academicStart = t.year - 1;
      semester = 2;
    }
    final roc = academicStart - 1911;
    return semester == 1 ? CourseTerms('$roc-1', '$roc-2') : CourseTerms('$roc-2', '${roc + 1}-1');
  }

  final String current;
  final String next;

  /// The choices for a course whose term is [own] (null for a new one): current and next, and [own] first when it
  /// is neither (an earlier term, or a school's own term string), so saving the course as it is keeps it.
  List<String> choicesFor(String? own) => [if (own != null && own.isNotEmpty && own != current && own != next) own, current, next];
}

/// The course's term (SDD §22.62): this term (the default) or the next. A course of the next term stays off the
/// timetable until that term begins, which [USelect.helper] says. [own] is the course's saved term when editing.
class CourseTermSelect extends ConsumerWidget {
  const CourseTermSelect({super.key, required this.value, required this.onChanged, this.own, this.error});

  /// null = the current term.
  final String? value;

  /// Null = disabled.
  final ValueChanged<String>? onChanged;
  final String? own;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final terms = CourseTerms.at(ref.watch(clockProvider)().millisecondsSinceEpoch);
    final selected = value ?? terms.current;
    String label(String t) => t == terms.current
        ? l10n.courseTermCurrent(t)
        : t == terms.next
        ? l10n.courseTermNext(t)
        : t;
    return USelect<String>(
      key: const ValueKey('course-semester'),
      label: l10n.courseFieldSemester,
      options: [for (final t in terms.choicesFor(own)) USelectOption(t, label(t))],
      value: selected,
      onChanged: onChanged,
      error: error,
      helper: selected == terms.next ? l10n.courseTermNextHint : null,
    );
  }
}
