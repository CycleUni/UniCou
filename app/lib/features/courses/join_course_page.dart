import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'courses_repository.dart';

const _claimInvitation = 'courses.errClaimInvitation';

/// S-CRS-01: a student types the join code (and their student number) and lands in the course. When that number has an
/// unclaimed roster invitation, the page explains how to claim it instead (SDD §22.37).
class JoinCoursePage extends ConsumerStatefulWidget {
  const JoinCoursePage({super.key, this.initialCode});

  /// From the projector's QR (`?code=`). It fills the field; joining stays the student's own tap.
  final String? initialCode;

  @override
  ConsumerState<JoinCoursePage> createState() => _JoinCoursePageState();
}

class _JoinCoursePageState extends ConsumerState<JoinCoursePage> {
  final _code = TextEditingController();
  late final TextEditingController _studentNo;
  bool _busy = false;
  Object? _error;

  SignedIn? get _me {
    final a = ref.read(authStateProvider);
    return a is SignedIn ? a : null;
  }

  @override
  void initState() {
    super.initState();
    _code.text = _linkedCode() ?? '';
    _studentNo = TextEditingController(text: _me?.defaultStudentNo ?? '');
  }

  @override
  void didUpdateWidget(JoinCoursePage old) {
    super.didUpdateWidget(old);
    // Another join QR scanned while the page is open. Not while a code is on its way.
    if (widget.initialCode == old.initialCode || _busy) return;
    final linked = _linkedCode();
    if (linked == null) return;
    _code.text = linked;
    _error = null;
  }

  /// The link's code, or null when it is not one.
  String? _linkedCode() {
    final code = (widget.initialCode ?? '').toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    return code.length == ref.read(appConfigProvider).joinCodeLength ? code : null;
  }

  @override
  void dispose() {
    _studentNo.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final cid = await ref.read(coursesRepositoryProvider).join(_code.text.trim().toUpperCase(), studentNo: _studentNo.text.trim());
      container.invalidate(coursesProvider);
      if (mounted) context.go(Routes.course(cid));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final length = ref.watch(appConfigProvider).joinCodeLength;
    // Teachers and admins taking a course need no student number.
    final isStudent = _me?.role == GlobalRole.student;
    final error = _error;
    final claim = error is AppError && error.code == _claimInvitation ? error : null;
    return UPage(
      leading: UBackButton(onPressed: () => context.go(Routes.courses)),
      title: Text(l10n.courseJoin),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: claim != null
                ? _ClaimInvitation(
                    studentNo: _studentNo.text.trim(),
                    emailDomain: claim.extra['email_domain'] as String? ?? '',
                    onEdit: () => setState(() => _error = null),
                    onSignOut: () => ref.read(sessionProvider).logout(),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(l10n.courseJoinIntro),
                      const SizedBox(height: 16),
                      UTextField(
                        key: const ValueKey('join-code'),
                        controller: _code,
                        enabled: !_busy,
                        autofocus: true,
                        textAlign: TextAlign.center,
                        textCapitalization: TextCapitalization.characters,
                        style: Theme.of(context).textTheme.headlineSmall?.numerals.copyWith(letterSpacing: 6),
                        maxLength: length,
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), _UpperCase()],
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _code.text.length == length ? _join() : null,
                        label: l10n.courseJoinCode,
                        error: ErrorCodeMapper.fieldError(l10n, _error, 'code'),
                      ),
                      if (isStudent) ...[
                        const SizedBox(height: 12),
                        UTextField(
                          key: const ValueKey('join-student-no'),
                          controller: _studentNo,
                          enabled: !_busy,
                          autocorrect: false,
                          onSubmitted: (_) => _code.text.length == length ? _join() : null,
                          label: l10n.joinStudentNo,
                          helper: l10n.joinStudentNoHelp,
                          error: ErrorCodeMapper.fieldError(l10n, _error, 'student_no'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      ErrorBanner(error: _error),
                      const SizedBox(height: 12),
                      SubmitButton(label: l10n.courseJoinAction, busy: _busy, onPressed: _code.text.length == length ? _join : null),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// The number typed has an invitation nobody has claimed. It may be a typo that hit someone else's, so the first step
/// is checking the number; only then signing in with the school address.
class _ClaimInvitation extends StatelessWidget {
  const _ClaimInvitation({required this.studentNo, required this.emailDomain, required this.onEdit, required this.onSignOut});

  final String studentNo;
  final String emailDomain;
  final VoidCallback onEdit;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        key: const ValueKey('claim-invitation'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.claimTitle, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text(studentNo.isEmpty ? l10n.claimCheckNoNumber : l10n.claimCheck(studentNo)),
          const SizedBox(height: 12),
          Text(emailDomain.isEmpty ? l10n.claimSignInNoDomain : l10n.claimSignIn(emailDomain)),
          const SizedBox(height: 12),
          Text(l10n.claimAskTeacher),
          const SizedBox(height: 20),
          UButton(key: const ValueKey('claim-edit'), onPressed: onEdit, label: Text(l10n.claimEdit)),
          const SizedBox(height: 8),
          UButton.secondary(
            key: const ValueKey('claim-sign-out'),
            onPressed: onSignOut,
            icon: AppIcons.logOut,
            label: Text(l10n.claimSignOut),
          ),
        ],
      ),
    );
  }
}

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
