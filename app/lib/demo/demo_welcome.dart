import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n/locale.dart';
import '../core/theme/app_icons.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/page_ground.dart';
import '../core/theme/system_bars.dart';
import '../features/onboarding/welcome_page.dart';
import '../l10n/gen/app_localizations.dart';
import '../shared/ui/ui.dart';
import 'demo_backend.dart';
import 'demo_exams.dart';

/// Whether [page] opens the welcome page: it names neither a side (`?as=`, `?exam=`, `?quit=`) nor a page of the App.
/// `#/` is where the welcome page itself stands, so a reload stays on it.
bool demoShowsWelcome(Uri page) =>
    (!page.fragment.startsWith('/') || page.fragment == '/') &&
    demoStartPath(page.replace(fragment: '')) == null &&
    !WelcomeRole.values.any((r) => r.name == page.queryParameters['as']);

String _lang({required bool english}) => 'lang=${english ? 'en' : 'zh'}';

/// The query that opens the welcome page.
String demoWelcomeQuery({required bool english}) => '?${_lang(english: english)}';

/// The address, from the query on, of [role]'s side of the demo: on [path], or on Home. It always names the side, so
/// that it differs from the welcome page's by more than the hash and the browser loads it.
String demoRoleQuery(WelcomeRole role, {required bool english, required bool banner, String? path}) =>
    '?as=${role.name}&${_lang(english: english)}${banner ? '' : '&banner=0'}#${path ?? '/home'}';

/// Where each side's features are tried. Every path is one of test/demo/pages.json, which the tests walk.
List<WelcomeFeature> demoFeatures(WelcomeRole role, {required bool english}) {
  String t(String zh, String en) => english ? en : zh;
  const course = '/courses/$demoCourseId';
  return switch (role) {
    WelcomeRole.student => [
      (
        icon: AppIcons.userCheck,
        title: t('點名簽到', 'Check-in'),
        body: t('老師已開放點名，按下即可簽到', 'The teacher has opened check-in: tap to check in'),
        path: '$course/attendance',
      ),
      (
        icon: AppIcons.messageCircleQuestion,
        title: t('即時作答', 'Live questions'),
        body: t('進入課堂後，老師會開放一題', 'The teacher asks a question once you are in class'),
        path: '$course/live',
      ),
      (
        icon: AppIcons.clipboardList,
        title: t('作業', 'Assignments'),
        body: t('查看截止時間並繳交作業', 'See what is due and hand it in'),
        path: '$course/assignments',
      ),
      (
        icon: AppIcons.fileCheck,
        title: t('考試', 'Exams'),
        body: t('作答全螢幕、Take a Test 或 Safe Exam Browser 考試', 'Take a full-screen, Take a Test or Safe Exam Browser exam'),
        path: '$course/exams',
      ),
      (
        icon: AppIcons.calendarDays,
        title: t('課表', 'Timetable'),
        body: t('查看本學期的課與好友的課表', "See this term's classes and your friends' timetables"),
        path: '/timetable',
      ),
      (icon: AppIcons.history, title: t('錯題複習', 'Review'), body: t('複習答錯的題目', 'Go over questions you missed'), path: '/study'),
    ],
    WelcomeRole.teacher => [
      (
        icon: AppIcons.userCheck,
        title: t('點名簽到', 'Check-in'),
        body: t('開始點名，查看學生簽到', 'Start check-in and watch students arrive'),
        path: '$course/attendance',
      ),
      (
        icon: AppIcons.messageCircleQuestion,
        title: t('即時作答', 'Live questions'),
        body: t('開放題目，查看作答結果', 'Open a question and see the answers come in'),
        path: '$course/live',
      ),
      (
        icon: AppIcons.notebookPen,
        title: t('出題與考卷', 'Questions and exams'),
        body: t('新增題目、組成考卷或從檔案匯入', 'Write questions, build an exam or import from a file'),
        path: '$course/activities',
      ),
      (
        icon: AppIcons.clipboardList,
        title: t('作業', 'Assignments'),
        body: t('新增作業，查看繳交狀況並評分', 'Set assignments, see who handed in, and grade'),
        path: '$course/assignments',
      ),
      (
        icon: AppIcons.clipboardCheck,
        title: t('考試批改', 'Exam grading'),
        body: t('批改小考，查看監控與統計', 'Grade a quiz, and see its monitoring and statistics'),
        path: '$course/activities/${DemoBackend.examId}/grading',
      ),
      (
        icon: AppIcons.chartColumn,
        title: t('課程統計', 'Course statistics'),
        body: t('查看成績總表、出缺席與學習預警', 'See the gradebook, attendance and early warnings'),
        path: '$course/stats',
      ),
    ],
  };
}

/// The App's own welcome page (features/onboarding/) in front of the demo, without its notifications step: nothing can
/// be sent to a visitor. It stands alone: the App and its course load with the side [start] opens.
class DemoWelcome extends ConsumerStatefulWidget {
  const DemoWelcome({super.key, required this.start});
  final void Function(WidgetRef ref, WelcomeRole role, {String? path}) start;

  @override
  ConsumerState<DemoWelcome> createState() => _DemoWelcomeState();
}

class _DemoWelcomeState extends ConsumerState<DemoWelcome> {
  // A router for one page: with a plain Navigator the browser's back button would stay on it.
  late final _router = GoRouter(
    redirect: (_, state) => state.uri.path == '/' ? null : '/',
    routes: [GoRoute(path: '/', builder: _page)],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  Widget _page(BuildContext context, GoRouterState _) {
    final english = Localizations.localeOf(context).languageCode == 'en';
    return WelcomePage.trial(
      WelcomeTrial(
        note: english ? 'The course and the people are made up, and nothing you do is saved.' : '示範課程與人物皆為虛構，操作內容不會儲存。',
        featuresTitle: english ? 'Or start on a feature' : '或直接試一項功能',
        features: (role) => demoFeatures(role, english: english),
        start: (role, {path}) => widget.start(ref, role, path: path),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: _router,
    scrollBehavior: const UScrollBehavior(),
    builder: (_, child) => SystemBars(child: PageGround(child: child!)),
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    onGenerateTitle: (_) => UDocumentTitle.current,
    locale: ref.watch(languageProvider).locale,
    localeListResolutionCallback: (device, _) => resolveLocale(device),
    supportedLocales: supportedLocales,
    localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
  );
}
