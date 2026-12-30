import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';

/// One entry of the teaching staff's course navigation: the course tabs that belong to one moment of teaching. Every tab keeps
/// its own branch and address; a group only says where it is drawn. Students have no groups.
class CourseGroup {
  const CourseGroup(this.key, this.icon, this.label, {required this.opens, this.strip = const [], this.others = const []});

  final String key;
  final IconData icon;
  final String Function(AppLocalizations) label;

  /// The tab a press opens, always the same one.
  final String opens;

  /// The tabs on the strip above the page.
  final List<String> strip;

  /// Tabs that belong here without an entry on the strip.
  final List<String> others;

  bool holds(String tab) => tab == opens || strip.contains(tab) || others.contains(tab);
}

final courseGroups = [
  CourseGroup('teach', AppIcons.presentation, (l) => l.groupTeach, opens: 'live', strip: const ['live', 'attendance']),
  CourseGroup(
    'work',
    AppIcons.clipboardList,
    (l) => l.groupWork,
    opens: 'assignments',
    strip: const ['assignments', 'activities'],
    // A students' tab; staff reach it only by its address.
    others: const ['exams'],
  ),
  CourseGroup('news', AppIcons.megaphone, (l) => l.groupNews, opens: 'announcements', strip: const ['announcements', 'discussions']),
  // Its pages are a described list (the staff hub), not a strip.
  CourseGroup('students', AppIcons.users, (l) => l.groupStudents, opens: 'hub', others: const ['roster', 'stats']),
  CourseGroup('settings', AppIcons.settings, (l) => l.tabSettings, opens: 'settings'),
];

/// The index in [courseGroups] of the group [tab] belongs to.
int courseGroupOf(String tab) => courseGroups.indexWhere((g) => g.holds(tab));
