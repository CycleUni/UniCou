import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../alerts/alerts_page.dart';
import '../alerts/early_warning_page.dart';
import '../attendance/attendance_summary_page.dart';
import '../exports/exports_page.dart';
import '../grades/gradebook_page.dart';
import '../study/class_report_page.dart';

/// The stats tab's pages, nested under the course tab `stats`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> statsRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  // T-GRD-03 reuses the attendance summary (also reachable from the attendance tab).
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'attendance',
    builder: (_, state) => AttendanceSummaryPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'exports',
    builder: (_, state) => ExportsPage(
      courseId: state.pathParameters['cid']!,
      kind: state.uri.queryParameters['kind'],
      format: state.uri.queryParameters['format'],
    ),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'gradebook',
    builder: (_, state) => GradebookPage(courseId: state.pathParameters['cid']!),
  ),
  // Learning alerts (SDD §22.23), staff only; the daily alert push opens it.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'alerts',
    builder: (_, state) => AlertsPage(courseId: state.pathParameters['cid']!),
  ),
  // Early-warning draft (SDD §22.60), staff only; opened from the alerts page.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'early-warning',
    builder: (_, state) => EarlyWarningPage(courseId: state.pathParameters['cid']!),
  ),
  // After-class report (SDD §22.52.4), staff only.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'class-report',
    builder: (_, state) => ClassReportPage(courseId: state.pathParameters['cid']!),
  ),
];
