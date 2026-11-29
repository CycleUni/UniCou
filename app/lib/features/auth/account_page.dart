import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/locale.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/language_menu.dart';
import '../periods/personal_periods.dart';
import '../schools/school_settings.dart';
import 'account_settings.dart';

String roleLabel(AppLocalizations l10n, GlobalRole r) => switch (r) {
  GlobalRole.student => l10n.roleStudent,
  GlobalRole.ta => l10n.roleTa,
  GlobalRole.teacher => l10n.roleTeacher,
  GlobalRole.admin => l10n.roleAdmin,
};

/// `/me` (top-level 帳號): who am I, language, personal settings and push preferences (S-AUTH-02), the personal
/// period table (SDD §22.10), change password,
/// sign out (this device / everywhere).
class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    return Scaffold(
      // A top-level destination (帳號): no back button.
      appBar: AppBar(title: Text(l10n.accountTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(me.displayName),
                subtitle: Text('${me.email} · ${roleLabel(l10n, me.role)}'),
              ),
              if (me.canBecomeTeacher) const _BecomeTeacher(),
              if (!me.emailVerified) ListTile(leading: const Icon(Icons.mark_email_unread_outlined), title: Text(l10n.emailNotVerified)),
              ListTile(
                leading: const Icon(Icons.language),
                title: Text(l10n.languageTitle),
                subtitle: Text(languageLabel(l10n, ref.watch(languageProvider))),
                trailing: const LanguageMenuButton(),
              ),
              const Divider(),
              ProfileSettings(key: ValueKey('profile-${me.userId}'), me: me),
              const Divider(),
              SchoolSettings(me: me),
              const Divider(),
              NotifySettings(me: me),
              const Divider(),
              PersonalPeriodsSection(me: me),
              const Divider(),
              if (me.hasPassword)
                const _ChangePassword()
              else
                Padding(
                  key: const ValueKey('no-password'),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text(AppLocalizations.of(context).noPasswordNotice),
                ),
              const Divider(),
              ListTile(
                key: const ValueKey('logout'),
                leading: const Icon(Icons.logout),
                title: Text(l10n.logout),
                onTap: () => ref.read(sessionProvider).logout(),
              ),
              _LogoutAll(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Student → teacher switch (no approval). The role updates in place, so the course list gains "create".
class _BecomeTeacher extends ConsumerStatefulWidget {
  const _BecomeTeacher();

  @override
  ConsumerState<_BecomeTeacher> createState() => _BecomeTeacherState();
}

class _BecomeTeacherState extends ConsumerState<_BecomeTeacher> {
  bool _busy = false;
  Object? _error;

  Future<void> _switch() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.becomeTeacherTitle,
      message: l10n.becomeTeacherConfirm,
      confirmLabel: l10n.becomeTeacherAction,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).becomeTeacher();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.becomeTeacherDone)));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        ListTile(
          key: const ValueKey('become-teacher'),
          leading: const Icon(Icons.school_outlined),
          title: Text(l10n.becomeTeacherTitle),
          subtitle: Text(l10n.becomeTeacherHint),
          enabled: !_busy,
          onTap: _switch,
        ),
        ErrorBanner(error: _error),
      ],
    );
  }
}

class _LogoutAll extends ConsumerStatefulWidget {
  @override
  ConsumerState<_LogoutAll> createState() => _LogoutAllState();
}

class _LogoutAllState extends ConsumerState<_LogoutAll> {
  Object? _error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        ListTile(
          key: const ValueKey('logout-all'),
          leading: const Icon(Icons.devices_other),
          title: Text(l10n.logoutAll),
          onTap: () async {
            try {
              await ref.read(sessionProvider).logoutAll();
            } on Object catch (e) {
              if (mounted) setState(() => _error = e);
            }
          },
        ),
        ErrorBanner(error: _error),
      ],
    );
  }
}

class _ChangePassword extends ConsumerStatefulWidget {
  const _ChangePassword();

  @override
  ConsumerState<_ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends ConsumerState<_ChangePassword> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).changePassword(current: _current.text, next: _next.text);
      _current.clear();
      _next.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).passwordChanged)));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final minLen = ref.watch(appConfigProvider).passwordMinLength;
    final needsSignIn = _error is AppError && (_error! as AppError).code == 'auth.errRecentSignInRequired';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.changePasswordTitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('current-password'),
            controller: _current,
            enabled: !_busy,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: l10n.fieldCurrentPassword,
              errorText: ErrorCodeMapper.fieldError(l10n, _error, 'current_password'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('new-password'),
            controller: _next,
            enabled: !_busy,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: l10n.fieldNewPassword,
              helperText: l10n.passwordHint(minLen),
              errorText: ErrorCodeMapper.fieldError(l10n, _error, 'new_password'),
            ),
          ),
          const SizedBox(height: 8),
          ErrorBanner(error: _error),
          if (needsSignIn) TextButton(onPressed: () => ref.read(sessionProvider).logout(), child: Text(l10n.signInAgain)),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: SubmitButton(label: l10n.changePasswordAction, busy: _busy, onPressed: _submit),
          ),
        ],
      ),
    );
  }
}
