import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/courses_repository.dart';
import '../home/home_repository.dart';
import '../schools/schools_repository.dart';

/// Teacher accounts need approval (SDD §22.33): a student applies with a school only (the reviewer sees the account's own
/// name and email); the school's admins (or the platform's, for a school not in the list) approve or turn it down with
/// a reason.

/// Keeps a waiting application current (watched by the root widget): coming back to the app re-reads `GET /me` while
/// a student's application waits (a push re-reads it too, see PushService), and an approval reloads the course list
/// and Home so "create course" shows at once.
final teacherApplicationSyncProvider = Provider<void>((ref) {
  final lastSynced = <String, DateTime>{};
  const resumeCooldown = Duration(minutes: 3);
  final lifecycle = AppLifecycleListener(
    onResume: () {
      final me = ref.read(authStateProvider);
      if (me is SignedIn && me.role == GlobalRole.student && me.teacherApplication.isPending) {
        final now = DateTime.now();
        final prev = lastSynced[me.userId];
        if (prev != null && now.difference(prev) < resumeCooldown) return;
        lastSynced[me.userId] = now;
        unawaited(ref.read(sessionProvider).refreshMe());
      }
    },
  );
  ref.onDispose(lifecycle.dispose);
  ref.listen<AuthState>(authStateProvider, (prev, next) {
    if (prev is SignedIn && next is SignedIn && prev.userId == next.userId && prev.role != next.role) {
      ref
        ..invalidate(coursesProvider)
        ..invalidate(archivedCoursesProvider)
        ..invalidate(homeProvider);
    }
  });
});

/// The school select's value for "not in the list" (sent as `school_id: null`); a null value is "nothing picked yet".
const _notListed = '';

/// The application form: the school (or "not in the list"), nothing else. [initial] pre-fills it (applying again after
/// a rejection). Calls [onSubmitted] once the application is in.
class TeacherApplicationForm extends ConsumerStatefulWidget {
  const TeacherApplicationForm({super.key, required this.me, this.initial, this.onSubmitted, this.onCancel});
  final SignedIn me;
  final TeacherApplication? initial;
  final VoidCallback? onSubmitted;

  /// Shows a cancel button next to submit.
  final VoidCallback? onCancel;

  @override
  ConsumerState<TeacherApplicationForm> createState() => _TeacherApplicationFormState();
}

class _TeacherApplicationFormState extends ConsumerState<TeacherApplicationForm> {
  late String? _school = widget.initial != null ? (widget.initial!.school?.id ?? _notListed) : widget.me.school?.id;
  bool _checked = false;
  bool _busy = false;
  Object? _error;

  String? _schoolError(AppLocalizations l10n) =>
      ErrorCodeMapper.fieldError(l10n, _error, 'school_id') ?? (_checked && _school == null ? l10n.teacherApplySchoolRequired : null);

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _checked = true;
      _error = null;
    });
    if (_schoolError(l10n) != null) return;
    final toast = UToaster.of(context);
    setState(() => _busy = true);
    try {
      // Read before the call: an approval on the spot changes the account and may remove this form.
      final onSubmitted = widget.onSubmitted;
      final approved = await ref.read(sessionProvider).applyForTeacher(schoolId: _school == _notListed ? null : _school);
      toast.show(approved ? l10n.teacherApplyApproved : l10n.teacherApplySubmitted);
      onSubmitted?.call();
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
    final schools = ref.watch(schoolsProvider);
    final hasFieldError = ErrorCodeMapper.fieldError(l10n, _error, 'school_id') != null;
    return Column(
      key: const ValueKey('teacher-apply-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        schools.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: USpinner(size: 20, strokeWidth: 2)),
          ),
          error: (e, _) => Row(
            children: [
              Expanded(child: Text(ErrorCodeMapper.describe(context, e), style: theme.textTheme.bodyMedium)),
              UButton.quiet(onPressed: () => ref.invalidate(schoolsProvider), label: Text(l10n.retry)),
            ],
          ),
          data: (all) {
            // A school picked earlier that has since gone from the list is offered as "not in the list".
            final value = _school == null || _school == _notListed || all.any((s) => s.id == _school) ? _school : _notListed;
            return USelect<String>(
              key: const ValueKey('teacher-apply-school'),
              label: l10n.teacherApplySchool,
              value: value,
              error: _schoolError(l10n),
              helper: value == _notListed ? l10n.teacherApplySchoolNotListedHint : null,
              options: [for (final s in all) USelectOption(s.id, s.name), USelectOption(_notListed, l10n.teacherApplySchoolNotListed)],
              onChanged: _busy ? null : (v) => setState(() => _school = v),
            );
          },
        ),
        if (!hasFieldError) ErrorBanner(error: _error),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.onCancel != null)
              UButton.quiet(
                key: const ValueKey('teacher-apply-cancel'),
                onPressed: _busy ? null : widget.onCancel,
                label: Text(l10n.cancel),
              ),
            UButton(
              key: const ValueKey('teacher-apply-submit'),
              onPressed: _busy ? null : _submit,
              busy: _busy,
              label: Text(l10n.teacherApplySubmit),
            ),
          ],
        ),
      ],
    );
  }
}

/// Account › Profile: apply (no application), the waiting application with a withdraw button, or the reason it was
/// turned down with "edit and apply again". Students only; a teacher has nothing to apply for.
class TeacherApplicationSection extends ConsumerStatefulWidget {
  const TeacherApplicationSection({super.key, required this.me});
  final SignedIn me;

  @override
  ConsumerState<TeacherApplicationSection> createState() => _TeacherApplicationSectionState();
}

class _TeacherApplicationSectionState extends ConsumerState<TeacherApplicationSection> {
  bool _editing = false;
  bool _busy = false;
  Object? _error;

  Future<void> _withdraw() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.teacherApplyWithdraw,
      message: l10n.teacherApplyWithdrawConfirm,
      confirmLabel: l10n.teacherApplyWithdraw,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).withdrawTeacherApplication();
      toast.show(l10n.teacherApplyWithdrawn);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Self-service: no school, no form; the API decides, and with review on it still answers "waiting".
  /// D26: one confirmation first, stating the consequence, so a stray tap does not change the account.
  Future<void> _becomeTeacher() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.teacherApplyTitle,
      message: l10n.teacherApplyConfirmMessage,
      confirmLabel: l10n.teacherApplyTitle,
    );
    if (!ok || !mounted) return;
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final approved = await ref.read(sessionProvider).applyForTeacher(schoolId: widget.me.school?.id);
      toast.show(approved ? l10n.teacherApplyApproved : l10n.teacherApplySubmitted);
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
    final state = widget.me.teacherApplication;
    final app = state.application;
    final children = <Widget>[];

    if (state.isPending && app != null) {
      children.addAll([
        UObjectRow(
          key: const ValueKey('teacher-apply-pending'),
          leading: const Icon(AppIcons.hourglass),
          title: Text(l10n.teacherApplyPendingTitle),
          subtitle: Text(l10n.teacherApplyPendingBody),
        ),
        _Details(app: app),
        ErrorBanner(error: _error),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: UButton.secondary(
            key: const ValueKey('teacher-apply-withdraw'),
            onPressed: _busy ? null : _withdraw,
            busy: _busy,
            label: Text(l10n.teacherApplyWithdraw),
          ),
        ),
      ]);
    } else if (_editing) {
      children.addAll([
        Text(l10n.teacherApplyTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l10n.teacherApplyHint, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 12),
        TeacherApplicationForm(
          me: widget.me,
          initial: state.isRejected ? app : null,
          onSubmitted: () => setState(() => _editing = false),
          onCancel: () => setState(() => _editing = false),
        ),
      ]);
    } else if (state.isRejected && app != null) {
      children.addAll([
        UObjectRow(
          key: const ValueKey('teacher-apply-rejected'),
          leading: Icon(AppIcons.circleX, color: theme.colorScheme.error),
          title: Text(l10n.teacherApplyRejectedTitle),
          subtitle: Text(l10n.teacherApplyRejectedBody),
        ),
        if (app.rejectReason != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l10n.teacherApplyReason(app.rejectReason!), key: const ValueKey('teacher-apply-reason')),
          ),
        if (app.reviewedAt != null)
          Text(l10n.teacherApplyReviewedAt(dateTimeText(l10n, app.reviewedAt!)), style: theme.textTheme.bodySmall),
        _Details(app: app),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: UButton(
            key: const ValueKey('teacher-apply-reapply'),
            onPressed: () => setState(() => _editing = true),
            label: Text(l10n.teacherApplyReapply),
          ),
        ),
      ]);
    } else {
      children.add(
        UObjectRow(
          key: const ValueKey('teacher-apply'),
          leading: const Icon(AppIcons.graduationCap),
          title: Text(l10n.teacherApplyTitle),
          subtitle: Text(l10n.teacherApplyHint),
          trailing: _busy ? const USpinner(size: 20, strokeWidth: 2) : const Icon(AppIcons.chevronRight),
          onTap: _busy ? null : _becomeTeacher,
        ),
      );
    }

    if (_error != null && !state.isPending) children.add(ErrorBanner(error: _error));
    return Padding(
      key: const ValueKey('teacher-application'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

/// What was sent: when, and the school.
class _Details extends StatelessWidget {
  const _Details({required this.app});
  final TeacherApplication app;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label　',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            TextSpan(text: value),
          ],
        ),
        style: theme.textTheme.bodyMedium,
      ),
    );
    return Padding(
      key: const ValueKey('teacher-apply-details'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.teacherApplySentAt(dateTimeText(l10n, app.createdAt)), style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          line(l10n.teacherApplySchool, app.school?.name ?? l10n.teacherApplyNoSchool),
        ],
      ),
    );
  }
}

/// Home and the account menu: a card while a student's application waits or after it was turned down; it opens
/// Account › Profile, where the application is.
class TeacherApplicationNotice extends ConsumerWidget {
  const TeacherApplicationNotice({super.key, this.margin = EdgeInsets.zero});
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn || me.role != GlobalRole.student) return const SizedBox.shrink();
    final state = me.teacherApplication;
    if (!state.isPending && !state.isRejected) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final rejected = state.isRejected;
    return Padding(
      padding: margin,
      child: UObjectCard(
        key: ValueKey(rejected ? 'teacher-notice-rejected' : 'teacher-notice-pending'),
        // UObjectRow's padding, so this card's content lines up with the profile row above it.
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
        onTap: () => unawaited(context.push('${Routes.me}/profile')),
        child: Row(
          children: [
            Icon(
              rejected ? AppIcons.circleAlert : AppIcons.hourglass,
              size: 20,
              color: rejected ? theme.colorScheme.error : theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rejected ? l10n.teacherApplyRejectedTitle : l10n.teacherApplyPendingTitle, style: theme.textTheme.titleSmall),
                  Text(rejected ? l10n.teacherApplyRejectedBody : l10n.teacherApplyPendingBody, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(l10n.teacherApplyView, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
          ],
        ),
      ),
    );
  }
}

/// First sign-in of a new student account (SDD §22.33): asks once whether they are a teacher; ticking it shows the
/// application form. Skipping is fine: they can apply later under Account › Profile.
Future<void> showTeacherWelcome(BuildContext context, WidgetRef ref) async {
  final me = ref.read(authStateProvider);
  if (me is! SignedIn || !me.welcome) return;
  // Read before the await: a sign-out while the dialog is open disposes Home (and this ref).
  final session = ref.read(sessionProvider);
  await showUDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _WelcomeDialog(me: me),
  );
  session.finishWelcome();
}

class _WelcomeDialog extends ConsumerStatefulWidget {
  const _WelcomeDialog({required this.me});
  final SignedIn me;

  @override
  ConsumerState<_WelcomeDialog> createState() => _WelcomeDialogState();
}

class _WelcomeDialogState extends ConsumerState<_WelcomeDialog> {
  bool _teacher = false;
  bool _busy = false;
  Object? _error;

  /// Ticking is the whole step: the account becomes a teacher's at once (no school, no form).
  Future<void> _tick(bool v) async {
    setState(() {
      _teacher = v;
      _error = null;
    });
    if (!v) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      final approved = await ref.read(sessionProvider).applyForTeacher(schoolId: widget.me.school?.id);
      toast.show(approved ? l10n.teacherApplyApproved : l10n.teacherApplySubmitted);
      if (mounted) navigator.pop();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _teacher = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      key: const ValueKey('teacher-welcome'),
      title: Text(l10n.welcomeTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.welcomeBody),
          const SizedBox(height: 8),
          UCheckRow(
            key: const ValueKey('teacher-welcome-check'),
            padding: EdgeInsets.zero,
            title: Text(l10n.welcomeIAmTeacher),
            value: _teacher,
            onChanged: _busy ? null : _tick,
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Center(child: USpinner(size: 20, strokeWidth: 2)),
            ),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(
          key: const ValueKey('teacher-welcome-skip'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          label: Text(l10n.welcomeContinue),
        ),
      ],
    );
  }
}
