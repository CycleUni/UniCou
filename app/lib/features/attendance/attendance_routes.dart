import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../attendance/attendance_code_page.dart';
import '../attendance/attendance_records_page.dart';
import '../attendance/attendance_schedules_page.dart';
import '../attendance/attendance_summary_page.dart';
import '../attendance/attendance_table_page.dart';
import '../attendance/check_in_page.dart';
import '../attendance/gps_map_page.dart';
import '../attendance/my_attendance_page.dart';

/// The attendance tab's pages, nested under the course tab `attendance`. Every page opens full screen above the course frame
/// ([rootNavigatorKey]). Paths are part of the deep-link contract (`test/core/routing/route_paths_test.dart`).
List<RouteBase> attendanceRoutes(GlobalKey<NavigatorState> rootNavigatorKey) => [
  // One-tap entry from Home (students): straight to the check-in, above the shell.
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'check-in',
    builder: (_, state) => CheckInRoutePage(
      courseId: state.pathParameters['cid']!,
      autoSheetId: state.uri.queryParameters['sheet'],
      linkCode: state.uri.queryParameters['code'],
      linkExpiresAt: int.tryParse(state.uri.queryParameters['exp'] ?? ''),
    ),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'summary',
    builder: (_, state) => AttendanceSummaryPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'table',
    builder: (_, state) => AttendanceTablePage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'schedules',
    builder: (_, state) => AttendanceSchedulesPage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: 'mine',
    builder: (_, state) => MyAttendancePage(courseId: state.pathParameters['cid']!),
  ),
  KeyedRoute(
    parentNavigatorKey: rootNavigatorKey,
    path: ':atid',
    builder: (_, state) => AttendanceRecordsPage(
      courseId: state.pathParameters['cid']!,
      attendanceId: state.pathParameters['atid']!,
      mode: state.uri.queryParameters['mode'],
    ),
    routes: [
      KeyedRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: 'map',
        builder: (_, state) => GpsMapPage(courseId: state.pathParameters['cid']!, attendanceId: state.pathParameters['atid']!),
      ),
      // Full screen for the projector: above the course shell.
      KeyedRoute(
        path: 'code',
        parentNavigatorKey: rootNavigatorKey,
        builder: (_, state) => AttendanceCodePage(courseId: state.pathParameters['cid']!, attendanceId: state.pathParameters['atid']!),
      ),
    ],
  ),
];
