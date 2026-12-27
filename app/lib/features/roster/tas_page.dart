import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'tas_repository.dart';

/// Teachers and TAs of a course (T-AUTH-02, SDD §22.14), with their level: primary teacher, teacher, TA.
/// Any teacher adds teachers (existing teacher accounts) or TAs and removes TAs; only the primary teacher
/// removes another teacher; a co-teacher may leave.
class TasPage extends ConsumerWidget {
  const TasPage({super.key, required this.courseId});
  final String courseId;

  Future<void> _invite(BuildContext context, WidgetRef ref) async {
    final message = await showUDialog<String>(
      context: context,
      builder: (_) => _InviteTaDialog(courseId: courseId),
    );
    if (message == null || !context.mounted) return;
    showToast(context, message);
    ref
      ..invalidate(staffProvider(courseId))
      ..invalidate(tasProvider(courseId));
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, StaffMember m, {required bool self}) async {
    final l10n = AppLocalizations.of(context);
    final teacher = m.level != StaffLevel.ta;
    final title = self ? l10n.teacherLeave : (teacher ? l10n.teacherRemove : l10n.taRemove);
    final message = self
        ? l10n.teacherLeaveConfirm
        : teacher
        ? l10n.teacherRemoveConfirm(m.displayName)
        : l10n.taRemoveConfirm(m.displayName);
    if (!await confirm(context, title: title, message: message, confirmLabel: title, destructive: true)) return;
    try {
      if (teacher) {
        await ref.read(staffRepositoryProvider).removeTeacher(courseId, m.userId);
      } else {
        await ref.read(tasRepositoryProvider).remove(courseId, m.userId);
      }
      if (!context.mounted) return;
      if (self) {
        ref.invalidate(coursesProvider);
        context.go(Routes.courses);
        return;
      }
      showToast(context, teacher ? l10n.teacherRemoved : l10n.taRemoved);
      ref
        ..invalidate(staffProvider(courseId))
        ..invalidate(tasProvider(courseId));
    } on Object catch (e) {
      if (!context.mounted) return;
      showToast(context, ErrorCodeMapper.describe(context, e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final staff = ref.watch(staffProvider(courseId));
    // Another teacher added or removed someone (SDD 9.4.4).
    listenCourseChanged(
      ref,
      courseId,
      'roster',
      () => ref
        ..invalidate(staffProvider(courseId))
        ..invalidate(tasProvider(courseId)),
      active: () => ref.context.mounted,
      ledger: ref.watch(hintLedgerProvider((courseId, 'staff'))),
    );
    final course = ref.watch(courseProvider(courseId)).value;
    final me = ref.watch(authStateProvider);
    final myId = me is SignedIn ? me.userId : '';
    final iAmTeacher = course?.role == CourseRole.owner;
    final iAmPrimary = course?.isPrimary ?? false;
    return UPage(
      leading: UBackButton(key: const ValueKey('tas-back'), onPressed: () => context.pop()),
      title: Text(l10n.staffTitle),
      actions: [
        if (iAmTeacher)
          UButton.quiet(
            key: const ValueKey('invite-ta'),
            onPressed: () => _invite(context, ref),
            icon: AppIcons.userPlus,
            label: Text(l10n.staffAdd),
          ),
      ],
      onRefresh: () => ref.refresh(staffProvider(courseId).future),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: AsyncView<List<StaffMember>>(
            value: staff,
            describeError: ErrorCodeMapper.describe,
            onRetry: () => ref.invalidate(staffProvider(courseId)),
            data: (list) => ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text(l10n.staffIntro)),
                for (final (i, m) in list.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: UListRow(
                      key: ValueKey('ta-${m.userId}'),
                      first: i == 0,
                      leading: SizedBox(
                        width: 40,
                        child: Icon(m.level == StaffLevel.ta ? AppIcons.idCard : AppIcons.graduationCap),
                      ),
                      title: Text(m.displayName),
                      subtitle: Text(m.email),
                      trailing: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PaperTag(
                            switch (m.level) {
                              StaffLevel.primary => l10n.staffLevelPrimary,
                              StaffLevel.teacher => l10n.staffLevelTeacher,
                              StaffLevel.ta => l10n.staffLevelTa,
                            },
                            key: ValueKey('staff-level-${m.userId}'),
                            variant: m.level == StaffLevel.primary ? PaperTagVariant.brick : PaperTagVariant.muted,
                          ),
                          // Who may remove whom: any teacher → TAs; the primary → teachers; a teacher → themselves.
                          if (iAmTeacher &&
                              (m.level == StaffLevel.ta ||
                                  (m.level == StaffLevel.teacher && (iAmPrimary || m.userId == myId))))
                            UIconButton(
                              key: ValueKey('remove-ta-${m.userId}'),
                              tooltip: m.userId == myId ? l10n.teacherLeave : l10n.staffRemove,
                              icon: m.userId == myId ? AppIcons.logOut : AppIcons.userMinus,
                              onPressed: () => _remove(context, ref, m, self: m.userId == myId),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InviteTaDialog extends ConsumerStatefulWidget {
  const _InviteTaDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_InviteTaDialog> createState() => _InviteTaDialogState();
}

class _InviteTaDialogState extends ConsumerState<_InviteTaDialog> {
  /// Adding a teacher (existing teacher account) or a TA (any e-mail; unknown ones get a pending invitation).
  bool _teacher = false;
  final _email = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final l10n = AppLocalizations.of(context);
      final String message;
      if (_teacher) {
        final already = await ref.read(staffRepositoryProvider).addTeacher(widget.courseId, _email.text.trim());
        message = already ? l10n.teacherAlreadyMember : l10n.teacherAdded;
      } else {
        final r = await ref.read(tasRepositoryProvider).add(widget.courseId, email: _email.text.trim(), displayName: _name.text.trim());
        message = r.alreadyMember
            ? l10n.taAlreadyMember
            : r.createdAccount
            ? l10n.taInvitedNewAccount
            : l10n.taInvited;
      }
      if (mounted) Navigator.of(context).pop(message);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    return UDialog(
      title: Text(l10n.staffAdd),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              USegmented<bool>(
                key: const ValueKey('staff-kind'),
                expand: true,
                segments: [
                  USegment(value: false, label: l10n.staffLevelTa, icon: AppIcons.idCard),
                  USegment(value: true, label: l10n.staffLevelTeacher, icon: AppIcons.graduationCap),
                ],
                selected: _teacher,
                onChanged: _busy ? null : (v) => setState(() => _teacher = v),
              ),
              const SizedBox(height: 8),
              Text(_teacher ? l10n.staffTeacherHint : l10n.staffTaHint, style: Theme.of(context).textTheme.bodyMedium),
              UTextField(
                key: const ValueKey('ta-email'),
                controller: _email,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                label: l10n.fieldEmail,
                error: err('email'),
              ),
              if (!_teacher)
                UTextField(
                  key: const ValueKey('ta-name'),
                  controller: _name,
                  enabled: !_busy,
                  onSubmitted: (_) => _save(),
                  label: l10n.fieldDisplayName,
                  helper: l10n.optional,
                  error: err('display_name'),
                ),
              const SizedBox(height: 12),
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('ta-save'), label: l10n.staffAdd, busy: _busy, onPressed: _save),
      ],
    );
  }
}
