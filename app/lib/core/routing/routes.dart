/// Route paths (SDD §16.4). go_router paths are relative to `<base href>`, so `/app/courses/x` in route
/// mode is `/courses/x` here.
class Routes {
  const Routes._();

  static const splash = '/';
  static const login = '/login';

  /// Signed in, but the Terms of Service / Privacy Policy changed since this account accepted them.
  static const consent = '/consent';

  /// Signed-in landing (top-level shell, first destination).
  static const home = '/home';
  static const timetable = '/timetable';
  static const courses = '/courses';
  static const joinCourse = '/courses/join';
  static const archivedCourses = '/courses/archived';
  static String course(String cid) => '/courses/$cid';
  static String courseSetup(String cid) => '/courses/$cid/setup';
  static String courseTab(String cid, String tab) => '/courses/$cid/$tab';

  /// An exam on its own full-screen page (also where Safe Exam Browser and Take a Test start).
  /// [from] `exams`: back returns to the exams tab instead of the live tab.
  static String exam(String cid, String aid, {String? from}) => '/courses/$cid/exam/$aid${from == null ? '' : '?from=$from'}';

  /// An exam-only session (signed in inside Safe Exam Browser / Take a Test, docs/05-seb-api.md §4.2): its exam, and
  /// nothing else; [examEnded] once it is over; [examCode] to type a short code there when signed out (§4.3).
  static const examSession = '/exam-session';
  static const examEnded = '/exam-ended';
  static const examCode = '/exam-code';
  static String examCodeFor(String cid, String aid) => Uri(path: examCode, queryParameters: {'cid': cid, 'aid': aid}).toString();

  /// The course and exam of an exam page's path (`/courses/{cid}/exam/{aid}`), or null.
  static ({String cid, String aid})? examOf(String path) {
    final m = RegExp(r'^/courses/([^/]+)/exam/([^/]+)$').firstMatch(path);
    return m == null ? null : (cid: m.group(1)!, aid: m.group(2)!);
  }

  /// A student's exams tab: every exam of the course (today's are also on the live tab).
  static String exams(String cid) => '/courses/$cid/exams';

  /// The student's check-in screen; [sheet] = opened for that sheet by one tap (it checks in if no code is needed).
  static String checkIn(String cid, {String? sheet}) => '/courses/$cid/attendance/check-in${sheet == null ? '' : '?sheet=$sheet'}';
  static const me = '/me';

  /// Account › Profile. Notices about the account's role open it.
  static const profileSection = '$me/profile';

  /// The notification center (the home bell and the desktop sidebar open it).
  static const notifications = '/notifications';

  /// The questions destination (SDD §22.74): the review of missed questions and the person's own question sets.
  static const questions = '/questions';
  static const questionsReview = '/questions?tab=review';
  static const questionSets = '/questions?tab=sets';
  static const questionImport = '/questions/import';

  /// One question set; [select] opens it with every question ticked, ready to be added to a course.
  static String questionSet(String id, {bool select = false}) => '/questions/$id${select ? '?select=all' : ''}';

  /// Practice of a set: every question, or only the ones missed last time.
  /// [parts]: only these parts of the set, by their place among them.
  static String questionPractice(String id, {bool wrong = false, bool shuffle = false, List<int> parts = const []}) {
    final q = [if (wrong) 'only=wrong', if (shuffle) 'shuffle=1', if (parts.isNotEmpty) 'parts=${parts.join(',')}'].join('&');
    return '/questions/$id/practice${q.isEmpty ? '' : '?$q'}';
  }

  /// Editing one question of a set; without [itemId], a new one.
  static String questionEdit(String id, [String? itemId]) => '/questions/$id/edit${itemId == null ? '' : '?item=$itemId'}';

  /// Somebody's question set behind its share link, `<site>/shared-questions?key=<token>` (SDD §22.82). Outside [questions],
  /// where any name would be a set's id; the token is in the query, which analytics and the remembered page leave out.
  static const sharedQuestions = '/shared-questions';
  static String sharedQuestionSet(String token) => Uri(path: sharedQuestions, queryParameters: {'key': token}).toString();

  /// A school's teacher invitation link, `<site>/teacher-invite?key=<token>` (SDD §22.114).
  static const teacherInvite = '/teacher-invite';

  /// Address of the review page in notifications (SDD §22.52); shows [questionsReview].
  static const study = '/study';

  /// Teacher FAQ and support contact (SDD §22.44).
  static const teacherFaq = '/help/teacher';

  /// Public profile behind a share link, `<site>/@username` (SDD §22.13); [pass] is a friend pass from a QR.
  static String profile(String username, {String? pass}) =>
      Uri(path: '/@$username', queryParameters: pass == null ? null : {'pass': pass}).toString();

  /// A notification leads to a page this version does not know (SDD §22.79). No route of its own: like every unknown
  /// address it shows the "please update" page.
  static const updateNeeded = '/update';

  /// Answering a teacher's question without an account, `<site>/guest?code=<code>`.
  static const guest = '/guest';

  /// Pages anyone may open, signed in or out, and stay on after signing in (profile links, guests).
  static bool isOpen(String path) => path == guest || (path.startsWith('/@') && path.length > 2);

  /// Reachable without a session.
  static const public = {login};

  /// Student-side pages a global `ta` account must not use (C-AUTH-03).
  static const studentOnly = {joinCourse};
}
