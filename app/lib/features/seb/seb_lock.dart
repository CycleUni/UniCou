import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/exam_lock.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'seb_env_stub.dart' if (dart.library.js_interop) 'seb_env_web.dart' as env;

/// SEB's quit URL in the generated settings (api `quitUrlOf`). Loading it quits SEB; when SEB does not catch it (a
/// teacher's template with another quit URL), the App shows how to quit instead.
const sebQuitPath = '/seb/quit';

final _examPath = RegExp(r'^/courses/([^/]+)/exam/([^/]+)/?$');

/// Inside Safe Exam Browser the App stays on the exam SEB was opened for (docs/05-seb-api.md §7): moving between
/// pages does not load a page, so SEB's URL filter never sees it. Null outside SEB. Without a known exam (opened
/// elsewhere, nothing kept), the student may pick an exam from their courses (examLockRedirect `pickExam`).
@immutable
class SebLock {
  const SebLock({this.courseId, this.activityId, this.openBook = false});

  final String? courseId;
  final String? activityId;

  /// Open-book exam: the course announcements (its materials) are reachable too (`options.open_book`).
  final bool openBook;

  String? get examPath => courseId == null || activityId == null ? null : Routes.exam(courseId!, activityId!);

  String encode() => '${courseId ?? ''}|${activityId ?? ''}|${openBook ? 1 : 0}';

  static SebLock? decode(String? v) {
    final p = v?.split('|');
    if (p == null || p.length != 3 || p[0].isEmpty || p[1].isEmpty) return null;
    return SebLock(courseId: p[0], activityId: p[1], openBook: p[2] == '1');
  }
}

/// The lock for an App started at [opened]: none outside SEB; the exam page it was opened at (SEB's start URL); else
/// the exam this SEB session started with ([stored], after a reload elsewhere); else an unknown exam.
SebLock? sebLockAtStart({required bool inSeb, required Uri opened, String? stored}) {
  if (!inSeb) return null;
  final m = _examPath.firstMatch(opened.path);
  if (m != null) {
    final kept = SebLock.decode(stored);
    final same = kept?.courseId == m[1] && kept?.activityId == m[2];
    return SebLock(courseId: m[1], activityId: m[2], openBook: same && kept!.openBook);
  }
  return SebLock.decode(stored) ?? const SebLock();
}

/// Read once at start-up (main.dart, web): null everywhere else and in tests unless overridden.
final sebLockAtStartProvider = Provider<SebLock?>((ref) => null);

/// Leaves SEB by loading its quit URL. Overridden in tests.
final sebLeaveProvider = Provider<void Function()>(
  (ref) =>
      () => env.leaveSafeExamBrowser(sebQuitPath),
);

/// Whether this page runs inside Safe Exam Browser, and what was kept for this SEB session (main.dart).
bool inSafeExamBrowser() => env.inSafeExamBrowser();
String? storedSebLock() => env.readSebLock();

class SebLockNotifier extends Notifier<SebLock?> {
  @override
  SebLock? build() {
    final lock = ref.read(sebLockAtStartProvider);
    if (lock?.examPath != null) env.writeSebLock(lock!.encode());
    return lock;
  }

  /// The exam page learned from the server whether its exam is open book (`GET …/seb/status`).
  void examStatus(String activityId, {required bool openBook}) {
    final lock = state;
    if (lock == null || lock.activityId != activityId || lock.openBook == openBook) return;
    state = SebLock(courseId: lock.courseId, activityId: lock.activityId, openBook: openBook);
    env.writeSebLock(state!.encode());
  }
}

final sebLockProvider = NotifierProvider<SebLockNotifier, SebLock?>(SebLockNotifier.new);

/// The router's guard while locked (examLockRedirect): where [location] may not be shown, the page to show instead.
String? sebLockRedirect(SebLock? lock, Uri location) {
  if (lock == null) return null;
  // The exam-only session's own pages (guards.dart) are the exam too: its page, the "exam over" page, the short code.
  const open = {Routes.splash, Routes.login, Routes.consent, Routes.examSession, Routes.examEnded, Routes.examCode, sebQuitPath};
  final exam = lock.examPath;
  if (exam == null) return examLockRedirect(location.path, home: Routes.courses, pickExam: true, open: open);
  return examLockRedirect(location.path, home: exam, courseId: lock.courseId, openBook: lock.openBook, open: open);
}

/// The exams this App learned are open book (`GET …/seb/status`): an exam-only session's lock (guards.dart) reads it,
/// as the SEB lock reads [SebLock.openBook].
class OpenBookExams extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void set(String activityId, {required bool openBook}) {
    if (state.contains(activityId) == openBook) return;
    state = openBook ? {...state, activityId} : ({...state}..remove(activityId));
  }
}

final openBookExamsProvider = NotifierProvider<OpenBookExams, Set<String>>(OpenBookExams.new);

/// Back on the exam page inside SEB: asks, then leaves SEB.
Future<void> confirmLeaveSeb(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final leave = await showUDialog<bool>(
    context: context,
    builder: (ctx) => UDialog(
      title: Text(l10n.sebLeaveTitle),
      content: Text(l10n.sebLeaveBody),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(ctx).pop(false), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('seb-leave-confirm'), onPressed: () => Navigator.of(ctx).pop(true), label: Text(l10n.sebLeaveConfirm)),
      ],
    ),
  );
  if (leave == true) ref.read(sebLeaveProvider)();
}
