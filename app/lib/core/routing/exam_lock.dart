import 'routes.dart';

final _examPage = RegExp(r'^/courses/[^/]+/exam/[^/]+/?$');
final _examLists = RegExp(r'^/courses(/[^/]+(/(live|exams))?)?/?$');

/// Where an App locked to one exam may go (docs/05-seb-api.md §7). One rule for both locks: inside Safe Exam Browser
/// (seb_lock.dart, the exam SEB was opened for) and in an exam-only session (guards.dart, the session's exam):
///  - [home], the page that shows the exam, and the [open] pages (start-up, sign-in, the exam browser's own pages);
///  - an open-book exam: its course's announcements, the list and each one ([courseId], [openBook]);
///  - [pickExam], SEB opened at a page that is not an exam's (a teacher's template): any exam page, and the course
///    pages that list exams (the course list, a course, its live and exams tabs), so the student can pick theirs.
/// Null when [path] may be shown; else [home]. The server keeps enforcing everything: this keeps a student from
/// wandering into the rest of the App.
String? examLockRedirect(
  String path, {
  required String home,
  String? courseId,
  bool openBook = false,
  bool pickExam = false,
  Set<String> open = const {},
}) {
  if (path == home || open.contains(path)) return null;
  if (openBook && courseId != null) {
    final materials = Routes.courseTab(courseId, 'announcements');
    final rest = path.startsWith('$materials/') ? path.substring(materials.length + 1) : null;
    if (path == materials || (rest != null && rest.isNotEmpty && rest != 'new' && !rest.contains('/'))) return null;
  }
  if (pickExam && (_examPage.hasMatch(path) || _examLists.hasMatch(path))) return null;
  return home;
}
