/// The demo's three exams, one per kind of exam security, and the addresses that open them. Plain Dart: the build tools
/// use it too.
library;

const demoCourseId = '01a28bda-6bdf-7366-b486-75cb911f5b38';

enum DemoExam {
  fullscreen,
  tat,
  seb;

  String get id => 'demo-exam-$name';

  /// Opens only in its own program: SEB or Take a Test.
  bool get locked => this != fullscreen;

  String get path => '/courses/$demoCourseId/exam/$id';

  /// The value of `?exam=`.
  String param({required bool english}) => english ? '$name-en' : name;

  static DemoExam? byId(String id) => values.where((e) => e.id == id).firstOrNull;
}

/// The exam and language `?exam=` asks for; null when it is absent or unknown.
({DemoExam exam, bool english})? demoExamOf(Map<String, String> query) {
  for (final exam in DemoExam.values) {
    for (final english in [false, true]) {
      if (query['exam'] == exam.param(english: english)) return (exam: exam, english: english);
    }
  }
  return null;
}

/// Where the demo must go first, or null to leave the address alone. A hash that is not a route does not count as a page:
/// Take a Test leaves `#enforceLockdown` there.
String? demoStartPath(Uri page) {
  if (page.fragment.startsWith('/')) return null;
  final quit = page.queryParameters['quit'];
  if (quit == 'seb' || quit == 'seb-en') return '/seb/quit';
  return demoExamOf(page.queryParameters)?.exam.path;
}

/// The query of the address that ends SEB, in the exam's language.
String demoSebQuit({required bool english}) => english ? '?quit=seb-en' : '?quit=seb';

/// The SEB settings file, relative to the demo's address.
String demoSebFile({required bool english}) => 'seb/exam-${english ? 'en' : 'zh'}.seb';

/// The link that has SEB download the settings file and open it.
Uri demoSebLink(Uri base, {required bool english}) {
  final file = base.resolve(demoSebFile(english: english));
  return file.replace(scheme: file.isScheme('https') ? 'sebs' : 'seb');
}

/// The link that opens the exam in Windows Take a Test, locked down.
String demoTatLink(Uri base, {required bool english}) {
  final exam = base.replace(
    query: 'exam=${DemoExam.tat.param(english: english)}',
    fragment: 'enforceLockdown',
  );
  return 'ms-edu-secureassessment:$exam';
}
