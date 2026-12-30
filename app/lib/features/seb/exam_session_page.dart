import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/app_error.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../exam/exam_entry.dart';
import '../exam/exam_head.dart';
import '../live/student_answer.dart' show StudentActivityView;
import '../outbox/outbox.dart';
import '../outbox/outbox_notices.dart';
import 'seb_gate.dart';
import 'seb_lock.dart';

/// The one page of an exam-only session (signed in inside Safe Exam Browser / Take a Test with a sign-in code,
/// docs/05-seb-api.md §4.2): the exam, behind the usual gate, and no way to the rest of the app. When the session's
/// end comes, the account is read again: a session that was extended carries on, one that is over ends, and the
/// router shows [ExamEndedPage].
class ExamSessionPage extends ConsumerStatefulWidget {
  const ExamSessionPage({super.key});

  @override
  ConsumerState<ExamSessionPage> createState() => _ExamSessionPageState();
}

class _ExamSessionPageState extends ConsumerState<ExamSessionPage> {
  Timer? _end;
  DateTime? _endsAt;

  void _watch(DateTime endsAt) {
    if (_endsAt == endsAt) return;
    _endsAt = endsAt;
    _end?.cancel();
    final wait = endsAt.difference(DateTime.now()) + const Duration(seconds: 1);
    _end = Timer(wait.isNegative ? Duration.zero : wait, () => unawaited(ref.read(sessionProvider).refreshMe()));
  }

  @override
  void dispose() {
    _end?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authStateProvider);
    final exam = me is SignedIn ? me.examSession : null;
    if (exam == null) return const UPage(body: Center(child: USpinner()));
    _watch(exam.endsAt);
    final l10n = AppLocalizations.of(context);
    return ExamHeadPage(
      key: const ValueKey('exam-session-page'),
      automaticallyImplyLeading: false,
      name: l10n.examPageTitle,
      actions: [
        // An open-book exam (its status, SebGate): the course's announcements, the only other pages of this session.
        if (ref.watch(openBookExamsProvider).contains(exam.activityId))
          UButton.quiet(
            key: const ValueKey('seb-materials'),
            onPressed: () => context.go(Routes.courseTab(exam.courseId, 'announcements')),
            label: Text(l10n.sebOpenBookMaterials),
          ),
      ],
      body: SebGate(
        activityId: exam.activityId,
        child: ExamEntryGate(
          courseId: exam.courseId,
          activityId: exam.activityId,
          // This session has no page to go back to: someone else's sign-in ends here.
          onLeave: () => unawaited(ref.read(sessionProvider).logout()),
          child: StudentActivityView(courseId: exam.courseId, activityId: exam.activityId),
        ),
      ),
    );
  }
}

/// After an exam-only session is over: nothing more to do in the exam browser but leave it. The hand-in's
/// state is said here too (D4) — from the receipt snapshot, which survives the sign-out that brought the
/// student here, or from the outbox store after a restart.
class ExamEndedPage extends ConsumerWidget {
  const ExamEndedPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Only the most recent exam hand-in: an earlier exam's receipt is not this session's answer.
    final examReceipts = [
      for (final e in ref.watch(sendReceiptsProvider).values)
        if (e.send.kind == SendKind.exam) e,
    ]..sort((a, b) => b.send.pressedAt.compareTo(a.send.pressedAt));
    final receipts = examReceipts.take(1).toList();
    // Signed out by now: the entries to read are those of who sat the exam here, and nobody else's.
    final owner = ref.read(sendReceiptsProvider.notifier).owner;
    return UPage(
      key: const ValueKey('exam-ended-page'),
      automaticallyImplyLeading: false,
      body: _Narrow(
        children: [
          Icon(AppIcons.shieldCheck, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(l10n.examSessionEndedTitle, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(l10n.examSessionEndedBody, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          if (receipts.isNotEmpty)
            for (final e in receipts) OutboxNotice(key: ValueKey('exam-ended-outbox-${e.send.targetId}'), entry: e)
          else if (owner != null)
            // Without an owner (the app started again since) it cannot be told, so nothing is claimed either way.
            FutureBuilder<List<OutboxEntry>>(
              future: ref.read(outboxStoreProvider).all(userId: owner),
              builder: (context, snap) {
                final data = snap.data;
                if (data == null) return const SizedBox.shrink();
                final stored = [
                  for (final e in data)
                    if (e.send.kind == SendKind.exam) e,
                ];
                if (stored.isEmpty) {
                  return Text(
                    l10n.examSessionNoPending,
                    key: const ValueKey('exam-ended-no-pending'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final e in stored) OutboxNotice(key: ValueKey('exam-ended-outbox-${e.send.targetId}'), entry: e)],
                );
              },
            ),
          const SizedBox(height: 20),
          // SEB's quit page (its `quitURL`, docs/05-seb-api.md §5), which makes Safe Exam Browser close.
          UButton(key: const ValueKey('exam-ended-quit'), onPressed: () => ref.read(sebLeaveProvider)(), label: Text(l10n.examSessionQuit)),
          const SizedBox(height: 8),
          UButton.quiet(
            key: const ValueKey('exam-ended-login'),
            onPressed: () {
              ref.read(sessionNoticeProvider.notifier).clear();
              context.go(Routes.login);
            },
            label: Text(l10n.examSessionToLogin),
          ),
        ],
      ),
    );
  }
}

/// Signed out inside the exam browser on an exam's page (the settings file carries no code, or it ran out): the
/// student types the short code their own signed-in device shows (docs/05-seb-api.md §4.3).
class ExamCodePage extends ConsumerStatefulWidget {
  const ExamCodePage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ExamCodePage> createState() => _ExamCodePageState();
}

class _ExamCodePageState extends ConsumerState<ExamCodePage> {
  final _code = TextEditingController();
  bool _busy = false;
  Object? _error;
  bool _wrong = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _wrong = false;
    });
    try {
      await ref.read(sessionProvider).examShortLogin(activityId: widget.activityId, code: code);
    } on AppError catch (e) {
      if (mounted) setState(() => e.status == 401 || e.status == 400 ? _wrong = true : _error = e);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UPage(
      key: const ValueKey('exam-code-page'),
      automaticallyImplyLeading: false,
      title: Text(l10n.examCodeTitle),
      body: _Narrow(
        children: [
          Text(l10n.examCodeBody, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          UTextField(
            key: const ValueKey('exam-code-field'),
            controller: _code,
            label: l10n.examCodeLabel,
            hint: 'ABCD-EFGH',
            error: _wrong ? l10n.examCodeWrong : null,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            maxLength: 9,
            showCounter: false,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9 -]'))],
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          if (_error != null) ...[ErrorBanner(error: _error), const SizedBox(height: 12)],
          UButton(
            key: const ValueKey('exam-code-submit'),
            onPressed: _busy ? null : _submit,
            busy: _busy,
            label: Text(l10n.examCodeSubmit),
          ),
          const SizedBox(height: 8),
          UButton.quiet(
            key: const ValueKey('exam-code-account'),
            onPressed: () => context.go('${Routes.login}?from=${Uri.encodeComponent(Routes.exam(widget.courseId, widget.activityId))}'),
            label: Text(l10n.examCodeUseAccount),
          ),
        ],
      ),
    );
  }
}

class _Narrow extends StatelessWidget {
  const _Narrow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24).clearOfBottom(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
    ),
  );
}
