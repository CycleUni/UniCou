import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/config/env.dart';
import '../../core/l10n/locale.dart';
import '../../core/layout/list_detail.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/language_menu.dart';
import '../periods/personal_periods.dart';
import '../schools/school_settings.dart';
import '../timetable/calendar_feed.dart';
import '../timetable/class_reminders.dart';
import 'account_settings.dart';
import 'passkeys_section.dart';
import 'sign_in_methods.dart';
import 'teacher_application.dart';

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
  school('school', AppIcons.landmark),
  periods('periods', AppIcons.clock),
  notifications('notifications', AppIcons.bell),
  calendar('calendar', AppIcons.calendarSync),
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
    calendar => l10n.calendarFeedTitle,
    language => l10n.languageTitle,
  };
}

const _groups = <(String Function(AppLocalizations), List<AccountSection>)>[
  (_groupAccount, [AccountSection.profile, AccountSection.privacy, AccountSection.security]),
  (_groupClasses, [AccountSection.school, AccountSection.periods, AccountSection.notifications, AccountSection.calendar]),
  (_groupPrefs, [AccountSection.language]),
];
String _groupAccount(AppLocalizations l) => l.accountGroupAccount;
String _groupClasses(AppLocalizations l) => l.accountGroupClasses;
String _groupPrefs(AppLocalizations l) => l.accountGroupPrefs;

/// `/me` (top-level 帳號) and `/me/<section>`, laid out like UniBooks' account dashboard: a profile card,
/// then a menu in titled groups — 我的 (profile with the teacher application, sign-in & security), 上課 (school, class periods, push
/// notifications and class reminders, calendar subscription), 偏好 (language) — ending with sign out. Wide windows show the menu beside
/// the open section (the first one by default); phones show the menu at `/me` and each section as a
/// page of its own with a back button.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key, this.section});

  /// null = the menu (phones) / the first section (wide).
  final AccountSection? section;

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  @override
  void initState() {
    super.initState();
    // Name, address, language and username are changed in the account centre: fetch them as they are now.
    unawaited(ref.read(sessionProvider).syncMe());
  }

  AccountSection? get section => widget.section;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    final twoPanes = ListDetail.isSideBySide(context);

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
        const TeacherApplicationNotice(margin: EdgeInsets.fromLTRB(16, 8, 16, 0)),
        for (final (title, all) in _groups) ...[
          if (all.any((s) => s != AccountSection.language || !systemLanguageOnly)) _GroupTitle(title(l10n)),
          for (final s in all.where((s) => s != AccountSection.language || !systemLanguageOnly))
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
        if (Env.aboutBase.isNotEmpty)
          URow(
            key: const ValueKey('account-about'),
            leading: const Icon(AppIcons.info),
            title: Text(l10n.aboutUniCou),
            onTap: () => openAbout(context, ref),
          ),
        if (me.canCreateCourses)
          URow(
            key: const ValueKey('account-teacher-faq'),
            leading: const Icon(AppIcons.info),
            title: Text(l10n.faqTitle),
            onTap: () => context.push(Routes.teacherFaq),
          ),
        for (final d in LegalDocument.values)
          URow(
            key: ValueKey('account-legal-${d.name}'),
            leading: const Icon(AppIcons.fileText),
            title: Text(d.label(l10n)),
            onTap: () => ref.read(openLegalDocumentProvider)(context, d.url(context, ref.read(appConfigProvider)), d.label(l10n)),
          ),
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
    final Widget body = switch (section) {
      AccountSection.profile => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileSettings(key: ValueKey('profile-${me.userId}'), me: me, showTitle: showTitle),
          const RuleDivider(height: 16),
          UsernameSettings(key: ValueKey('username-${me.userId}'), me: me),
          if (me.showsTeacherApplication) ...[
            const RuleDivider(height: 16),
            TeacherApplicationSection(key: ValueKey('teacher-application-${me.userId}'), me: me),
          ],
        ],
      ),
      AccountSection.security => const _Security(),
      AccountSection.privacy => PrivacySettings(me: me, showTitle: showTitle),
      AccountSection.school => SchoolSettings(me: me, showTitle: showTitle),
      AccountSection.periods => PersonalPeriodsSection(me: me, showTitle: showTitle),
      AccountSection.notifications => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NotifySettings(me: me, showTitle: showTitle),
          const RuleDivider(height: 16),
          const ClassReminderSettingsSection(),
        ],
      ),
      AccountSection.calendar => CalendarFeedSettings(showTitle: showTitle),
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

/// Sign-in methods, signing out everywhere and deleting the account. With UniAuth accounts everything but UniCou's own
/// sessions belongs to the account center (the server refuses it here: `auth.errManagedByAccountCenter`).
class _Security extends ConsumerWidget {
  const _Security();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final center = ref.watch(appConfigProvider).accountCenterUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (center.isEmpty) const SignInMethodsSection() else _AccountCenter(url: center),
        const RuleDivider(height: 16),
        _LogoutAll(),
        const RuleDivider(height: 16),
        if (center.isEmpty) const _DeleteAccount() else _DeleteInAccountCenter(url: center),
      ],
    );
  }
}

class _AccountCenter extends ConsumerWidget {
  const _AccountCenter({required this.url});
  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('account-center'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(l10n.accountCenterTitle, style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(l10n.accountCenterIntro, style: theme.textTheme.bodySmall),
        ),
        URow(
          key: const ValueKey('account-center-manage'),
          leading: const Icon(AppIcons.circleUser),
          title: Text(l10n.accountCenterManage),
          onTap: () => openAccountPage(context, ref, url),
        ),
        const RuleDivider(height: 16),
        PasskeysSection(onAdd: () => openAccountPage(context, ref, url)),
      ],
    );
  }
}

/// The account center asks for its own confirmation; UniCou then anonymises its side (`account.deleted`).
class _DeleteInAccountCenter extends ConsumerWidget {
  const _DeleteInAccountCenter({required this.url});
  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final danger = Theme.of(context).colorScheme.error;
    return URow(
      key: const ValueKey('account-center-delete'),
      leading: Icon(AppIcons.trash2, color: danger),
      title: Text(l10n.deleteAccountTitle, style: TextStyle(color: danger)),
      subtitle: Text(l10n.accountCenterDeleteHint),
      onTap: () => openAccountPage(context, ref, url),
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
