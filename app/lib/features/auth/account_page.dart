import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/locale.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/list_detail.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/language_menu.dart';
import '../periods/personal_periods.dart';
import '../schools/school_settings.dart';
import 'account_settings.dart';
import 'sign_in_methods.dart';

String roleLabel(AppLocalizations l10n, GlobalRole r) => switch (r) {
  GlobalRole.student => l10n.roleStudent,
  GlobalRole.ta => l10n.roleTa,
  GlobalRole.teacher => l10n.roleTeacher,
  GlobalRole.admin => l10n.roleAdmin,
};

/// The pages of `/me`, grouped as UniBooks groups its account menu: each group answers one question
/// (who I am and how I sign in / how my classes reach me / how the app looks).
enum AccountSection {
  profile('profile', AppIcons.user),
  privacy('privacy', AppIcons.shieldCheck),
  security('security', AppIcons.lock),
  school('school', AppIcons.graduationCap),
  periods('periods', AppIcons.clock),
  notifications('notifications', AppIcons.bell),
  language('language', AppIcons.globe);

  const AccountSection(this.path, this.icon);

  /// `/me/<path>`.
  final String path;
  final IconData icon;

  static AccountSection? byPath(String? path) => values.where((s) => s.path == path).firstOrNull;

  String label(AppLocalizations l10n) => switch (this) {
    profile => l10n.profileTitle,
    privacy => l10n.privacyTitle,
    security => l10n.securityTitle,
    school => l10n.schoolTitle,
    periods => l10n.myPeriodsTitle,
    notifications => l10n.notifyTitle,
    language => l10n.languageTitle,
  };
}

const _groups = <(String Function(AppLocalizations), List<AccountSection>)>[
  (_groupAccount, [AccountSection.profile, AccountSection.privacy, AccountSection.security]),
  (_groupClasses, [AccountSection.school, AccountSection.periods, AccountSection.notifications]),
  (_groupPrefs, [AccountSection.language]),
];
String _groupAccount(AppLocalizations l) => l.accountGroupAccount;
String _groupClasses(AppLocalizations l) => l.accountGroupClasses;
String _groupPrefs(AppLocalizations l) => l.accountGroupPrefs;

/// `/me` (top-level 帳號) and `/me/<section>`, laid out like UniBooks' account dashboard: a profile card,
/// then a menu in titled groups — 我的 (profile with the switch to a teacher account, sign-in & security), 上課 (school, class periods, push
/// notifications), 偏好 (language) — ending with sign out. Wide windows show the menu beside
/// the open section (the first one by default); phones show the menu at `/me` and each section as a
/// page of its own with a back button.
class AccountPage extends ConsumerWidget {
  const AccountPage({super.key, this.section});

  /// null = the menu (phones) / the first section (wide).
  final AccountSection? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    final twoPanes = WindowSize.of(context).showsTwoPanes;

    if (!twoPanes && section != null) {
      return UPage(
        title: Text(section!.label(l10n)),
        body: _SectionBody(section: section!, me: me, showTitle: false),
      );
    }

    final open = section ?? AccountSection.profile;
    final menu = _AccountMenu(me: me, selected: twoPanes ? open : null);
    return UPage(
      // A top-level destination (帳號): no back button, also when a wide window shows `/me/<section>`.
      title: Text(l10n.accountTitle),
      automaticallyImplyLeading: false,
      body: twoPanes
          ? ListDetail(
              listWidth: 320,
              list: menu,
              detail: _SectionBody(key: ValueKey('account-detail-${open.path}'), section: open, me: me),
            )
          : Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: menu),
            ),
    );
  }
}

class _AccountMenu extends ConsumerWidget {
  const _AccountMenu({required this.me, required this.selected});
  final SignedIn me;

  /// Highlighted on wide windows, where the section shows beside the menu.
  final AccountSection? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return ListView(
      key: const ValueKey('account-menu'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        URow(
          leading: const Icon(AppIcons.circleUser, size: 40),
          title: Text(me.displayName),
          subtitle: Text('${me.email} · ${roleLabel(l10n, me.role)}'),
        ),
        if (!me.emailVerified) URow(leading: const Icon(AppIcons.mailWarning), title: Text(l10n.emailNotVerified)),
        for (final (title, sections) in _groups) ...[
          _GroupTitle(title(l10n)),
          for (final s in sections)
            URow(
              key: ValueKey('account-${s.path}'),
              leading: Icon(s.icon),
              title: Text(s.label(l10n)),
              // The current choice at a glance, as settings lists show it.
              subtitle: s == AccountSection.language ? Text(languageLabel(l10n, ref.watch(languageProvider))) : null,
              trailing: selected == null ? const Icon(AppIcons.chevronRight) : null,
              selected: s == selected,
              onTap: () => context.go('${Routes.me}/${s.path}'),
            ),
        ],
        const RuleDivider(height: 16),
        URow(
          key: const ValueKey('logout'),
          leading: const Icon(AppIcons.logOut),
          title: Text(l10n.logout),
          onTap: () => ref.read(sessionProvider).logout(),
        ),
      ],
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Semantics(
        header: true,
        child: Text(text, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
    );
  }
}

class _SectionBody extends StatelessWidget {
  const _SectionBody({super.key, required this.section, required this.me, this.showTitle = true});
  final AccountSection section;
  final SignedIn me;

  /// Phones name the section in the app bar; wide windows title it inside the pane.
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final Widget body = switch (section) {
      AccountSection.profile => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileSettings(key: ValueKey('profile-${me.userId}'), me: me, showTitle: showTitle),
          const RuleDivider(height: 16),
          UsernameSettings(key: ValueKey('username-${me.userId}'), me: me),
          if (me.canBecomeTeacher) ...[const RuleDivider(height: 16), const _BecomeTeacher()],
        ],
      ),
      AccountSection.security => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SignInMethodsSection(),
          const RuleDivider(height: 16),
          if (me.hasPassword)
            const _ChangePassword()
          else
            Padding(
              key: const ValueKey('no-password'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(l10n.noPasswordNotice),
            ),
          const RuleDivider(height: 16),
          _LogoutAll(),
          const RuleDivider(height: 16),
          const _DeleteAccount(),
        ],
      ),
      AccountSection.privacy => PrivacySettings(me: me, showTitle: showTitle),
      AccountSection.school => SchoolSettings(me: me, showTitle: showTitle),
      AccountSection.periods => PersonalPeriodsSection(me: me, showTitle: showTitle),
      AccountSection.notifications => NotifySettings(me: me, showTitle: showTitle),
      AccountSection.language => _LanguageChoices(showTitle: showTitle),
    };
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [body]),
      ),
    );
  }
}

/// The three language choices, the current one checked; picking one applies at once (and is saved to
/// the account, see LanguageController).
class _LanguageChoices extends ConsumerWidget {
  const _LanguageChoices({required this.showTitle});
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(languageProvider);
    return Column(
      key: const ValueKey('language-choices'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.languageTitle, style: Theme.of(context).textTheme.titleMedium),
          ),
        for (final p in LanguagePref.values)
          URow(
            key: ValueKey('language-${p.name}'),
            title: Text(languageLabel(l10n, p)),
            selected: p == current,
            trailing: p == current ? const Icon(AppIcons.check) : null,
            onTap: () => ref.read(languageProvider.notifier).set(p),
          ),
      ],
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
      if (mounted) showToast(context, l10n.becomeTeacherDone);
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
        URow(
          key: const ValueKey('become-teacher'),
          leading: const Icon(AppIcons.graduationCap),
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
        URow(
          key: const ValueKey('logout-all'),
          leading: const Icon(AppIcons.monitorSmartphone),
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

/// SDD §22.15: delete the account (asks twice: a confirm, then typing 刪除).
class _DeleteAccount extends ConsumerStatefulWidget {
  const _DeleteAccount();

  @override
  ConsumerState<_DeleteAccount> createState() => _DeleteAccountState();
}

class _DeleteAccountState extends ConsumerState<_DeleteAccount> {
  Object? _error;

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final typed = await showUDialog<bool>(
      context: context,
      builder: (context) {
        final ctrl = TextEditingController();
        return StatefulBuilder(
          builder: (context, setState) => UDialog(
            title: Text(l10n.deleteAccountTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.deleteAccountMessage),
                const SizedBox(height: 12),
                UTextField(
                  key: const ValueKey('delete-account-confirm-text'),
                  controller: ctrl,
                  label: l10n.deleteAccountTypeToConfirm(l10n.deleteAccountWord),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
            actions: [
              UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
              UButton.danger(
                key: const ValueKey('delete-account-confirm'),
                onPressed: ctrl.text.trim() == l10n.deleteAccountWord ? () => Navigator.of(context).pop(true) : null,
                label: Text(l10n.deleteAccountTitle),
              ),
            ],
          ),
        );
      },
    );
    if (typed != true || !mounted) return;
    try {
      await ref.read(sessionProvider).deleteAccount();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final danger = Theme.of(context).colorScheme.error;
    return Column(
      children: [
        URow(
          key: const ValueKey('delete-account'),
          leading: Icon(AppIcons.trash2, color: danger),
          title: Text(l10n.deleteAccountTitle, style: TextStyle(color: danger)),
          subtitle: Text(l10n.deleteAccountHint),
          onTap: _delete,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ErrorBanner(error: _error),
        ),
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
      if (mounted) showToast(context, AppLocalizations.of(context).passwordChanged);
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
          UTextField(
            key: const ValueKey('current-password'),
            controller: _current,
            enabled: !_busy,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            label: l10n.fieldCurrentPassword,
            error: ErrorCodeMapper.fieldError(l10n, _error, 'current_password'),
          ),
          const SizedBox(height: 8),
          UTextField(
            key: const ValueKey('new-password'),
            controller: _next,
            enabled: !_busy,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            label: l10n.fieldNewPassword,
            helper: l10n.passwordHint(minLen),
            error: ErrorCodeMapper.fieldError(l10n, _error, 'new_password'),
          ),
          const SizedBox(height: 8),
          ErrorBanner(error: _error),
          if (needsSignIn) UButton.quiet(onPressed: () => ref.read(sessionProvider).logout(), label: Text(l10n.signInAgain)),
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
