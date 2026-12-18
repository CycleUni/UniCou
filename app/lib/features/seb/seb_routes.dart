import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../seb/exam_session_page.dart';
import '../seb/seb_leave_page.dart';
import '../seb/seb_lock.dart';

/// Safe Exam Browser / Take a Test pages (docs/05-seb-api.md): an exam-only session, its end, the short code, SEB's quit URL.
List<RouteBase> sebRoutes() => [
  // Safe Exam Browser / Take a Test (docs/05-seb-api.md §4.2, §4.3): an exam-only session's one page, the page once
  // it is over, and the short code a signed-out student types there.
  GoRoute(path: Routes.examSession, builder: (_, _) => const ExamSessionPage()),
  GoRoute(path: Routes.examEnded, builder: (_, _) => const ExamEndedPage()),
  GoRoute(
    path: Routes.examCode,
    builder: (_, state) =>
        ExamCodePage(courseId: state.uri.queryParameters['cid'] ?? '', activityId: state.uri.queryParameters['aid'] ?? ''),
  ),
  // SEB's quit URL, shown only when SEB did not quit on it (docs/05-seb-api.md §7).
  GoRoute(path: sebQuitPath, builder: (_, _) => const SebLeavePage()),
];
