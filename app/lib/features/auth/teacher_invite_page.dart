import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/retry_policy.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import 'teacher_application.dart';

/// The school an invitation link is for (SDD §22.114). Read again for another account.
final teacherInviteProvider = FutureProvider.autoDispose.family<SchoolRef, String>((ref, token) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(sessionProvider).openTeacherInvite(token);
}, retry: noRetry);

/// Answers that trying again does not change.
const _refusals = {'users.errTeacherInviteInvalid', 'users.errTeacherInviteOtherSchool', 'users.errAlreadyTeacher', 'common.errForbidden'};

/// `/teacher-invite?key=…` (SDD §22.114): the teacher application with the invitation's school filled in. The link grants
/// nothing: the school approves the application. A waiting application shows as on the account page.
class TeacherInvitePage extends ConsumerStatefulWidget {
  const TeacherInvitePage({super.key, required this.token});
  final String token;

  @override
  ConsumerState<TeacherInvitePage> createState() => _TeacherInvitePageState();
}

class _TeacherInvitePageState extends ConsumerState<TeacherInvitePage> {
  bool _busy = false;
  Object? _error;

  void _back() => context.canPop() ? context.pop() : context.go(Routes.home);

  Future<void> _submit(SchoolRef school) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final approved = await ref.read(sessionProvider).applyForTeacher(schoolId: school.id, invite: widget.token);
      toast.show(approved ? l10n.teacherApplyApproved : l10n.teacherApplySubmitted);
      if (approved && mounted) context.go(Routes.home);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    return UPage(
      leading: UBackButton(onPressed: _back),
      title: Text(l10n.teacherApplyTitle),
      body: switch (me) {
        SignedIn() when me.role == GlobalRole.student && me.teacherApplication.isPending => _list([TeacherApplicationSection(me: me)]),
        SignedIn() => switch (ref.watch(teacherInviteProvider(widget.token))) {
          AsyncValue(error: final AppError error?) when _refusals.contains(error.code) => EmptyView(
            key: const ValueKey('teacher-invite-refused'),
            kind: EmptyKind.notFound,
            message: ErrorCodeMapper.describe(context, error),
          ),
          AsyncValue(:final error?) => ErrorView(
            error: error,
            subject: l10n.teacherApplyTitle,
            describe: ErrorCodeMapper.describe,
            onRetry: () => ref.invalidate(teacherInviteProvider(widget.token)),
          ),
          AsyncValue(value: final school?) => _list([
            UObjectRow(
              key: const ValueKey('teacher-invite-school'),
              leading: const Icon(AppIcons.graduationCap),
              title: Text(school.name),
              subtitle: Text(l10n.teacherInviteInvited),
            ),
            if (ErrorBanner.shows(_error)) ErrorBanner(error: _error),
            const SizedBox(height: 16),
            UButton(
              key: const ValueKey('teacher-invite-submit'),
              busy: _busy,
              onPressed: _busy ? null : () => _submit(school),
              label: Text(l10n.teacherApplySubmit),
            ),
          ]),
          _ => const ULoading(),
        },
        _ => const ULoading(),
      },
    );
  }

  Widget _list(List<Widget> children) => PageInsets(
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    builder: (context, padding) => ListView(padding: padding, children: children),
  );
}
