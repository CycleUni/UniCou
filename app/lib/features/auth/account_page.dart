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
import '../../core/theme/theme_mode.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/language_menu.dart';
import '../../shared/widgets/person_photo.dart';
import '../ai_changes/ai_change_pages.dart';
import '../ai_changes/ai_changes_notice.dart';
import '../periods/personal_periods.dart';
import '../schools/school_settings.dart';
import '../timetable/calendar_feed.dart';
import '../timetable/class_reminders.dart';
import 'account_settings.dart';
import 'mcp_connections_section.dart';
import 'passkeys_section.dart';
import 'teacher_application.dart';

String roleLabel(AppLocalizations l10n, GlobalRole r) => switch (r) {
  GlobalRole.student => l10n.roleStudent,
  GlobalRole.ta => l10n.roleTa,
  GlobalRole.teacher => l10n.roleTeacher,
  GlobalRole.admin => l10n.roleAdmin,
};

/// D16: the student FAQ, in a scrollable dialog (the teacher FAQ is its own page, SDD §22.44).
/// Every answer describes what the app does today.
Future<void> _showStudentFaq(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  final questions = [
    (l10n.faqStudentJoinQ, l10n.faqStudentJoinA),
    (l10n.faqStudentNoQ, l10n.faqStudentNoA),
    (l10n.faqStudentSebQ, l10n.faqStudentSebA),
    (l10n.faqStudentMissingQ, l10n.faqStudentMissingA),
  ];
  return showUDialog<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return UDialog(
        key: const ValueKey('student-faq'),
        title: Text(l10n.faqStudentTitle),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (q, a) in questions) ...[
              Semantics(header: true, child: Text(q, style: theme.textTheme.titleMedium)),
              const SizedBox(height: 4),
              Text(a, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
            ],
          ],
        ),
        actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
      );
    },
  );
}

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
  language('language', AppIcons.globe),
  appearance('appearance', AppIcons.contrast);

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
    appearance => l10n.appearanceTitle,
  };
}

const _groups = <(String Function(AppLocalizations), List<AccountSection>)>[
  (_groupAccount, [AccountSection.profile, AccountSection.privacy, AccountSection.security]),
  (_groupClasses, [AccountSection.school, AccountSection.periods, AccountSection.notifications, AccountSection.calendar]),
  (_groupPrefs, [AccountSection.language, AccountSection.appearance]),
];
String _groupAccount(AppLocalizations l) => l.accountGroupAccount;
String _groupClasses(AppLocalizations l) => l.accountGroupClasses;
String _groupPrefs(AppLocalizations l) => l.accountGroupPrefs;

/// `/me` (opened by the account button) and `/me/<section>`, laid out like UniBooks' account dashboard: a profile card,
/// then a menu in titled groups — Mine (profile with the teacher application, sign-in & security), Classes (school, class periods, push
/// notifications and class reminders, calendar subscription), Preferences (language) — ending with sign out. Wide windows show the menu beside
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
  /// The menu page has shown its first section beside it (a wide window).
  bool _besideMenu = false;

  @override
  void initState() {
    super.initState();
    // Name, address, language and username are changed in the account center: fetch them as they are now.
    unawaited(ref.read(sessionProvider).syncMe());
  }

  AccountSection? get section => widget.section;

  /// Opened from a link (`/me` is the first page of the stack) rather than pushed over the page the person was on.
  static bool _fromLink(GoRouter router) => router.routerDelegate.currentConfiguration.matches.firstOrNull?.matchedLocation == Routes.me;

  /// Back out of the account pages: to the page they were opened from, or Home. After a link to `/me/<section>` a wide
  /// window has the bare `/me` below, which looks the same, so popping would seem to do nothing.
  void _leave(BuildContext context) {
    final router = GoRouter.of(context);
    if (_fromLink(router) || !router.canPop()) {
      router.go(Routes.home);
    } else {
      router.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    final twoPanes = ListDetail.isSideBySide(context);

    final open = section ?? AccountSection.profile;
    final menu = _AccountMenu(
      me: me,
      selected: twoPanes ? open : null,
      onOpen: (s) {
        final router = GoRouter.of(context);
        final path = '${Routes.me}/${s.path}';
        if (_fromLink(router)) return router.go(path);
        // Never `go` from here: it would drop the shell underneath, and with it every tab's state.
        unawaited(twoPanes ? router.pushReplacement<void>(path) : router.push<void>(path));
      },
    );
    // A phone's page for one section: its own title and the usual way back. The same tree at every size, so a fold or a
    // rotation keeps what was typed; a section shown beside the menu waits behind it when a phone shows the menu.
    final single = !twoPanes && section != null;
    if (twoPanes) _besideMenu = true;
    return UPage(
      leading: single ? null : UBackButton(key: const ValueKey('account-back'), onPressed: () => _leave(context)),
      title: Text(single ? section!.label(l10n) : l10n.accountTitle),
      // Beside the menu (or on it) every section's; on a phone's own page, that section's.
      body: AiChangesNotice(
        courseId: null,
        pages: single ? AiChangePage.account.where((p) => p.name == section!.name).toSet() : AiChangePage.account,
        child: ListDetail(
          listWidth: 320,
          list: menu,
          detail: section == null && !_besideMenu
              ? null
              : _SectionBody(key: ValueKey('account-detail-${open.path}'), section: open, me: me, showTitle: !single),
          compactShowsDetail: section != null,
        ),
      ),
    );
  }
}

class _AccountMenu extends ConsumerWidget {
  const _AccountMenu({required this.me, required this.selected, required this.onOpen});
  final SignedIn me;
  final ValueChanged<AccountSection> onOpen;

  /// Highlighted on wide windows, where the section shows beside the menu.
  final AccountSection? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startsOver = ref.read(sessionProvider).startsOver;
    final l10n = AppLocalizations.of(context);
    return PageInsets(
      width: PageWidth.settings,
      padding: const EdgeInsets.symmetric(vertical: 8).clearOfBottom(context),
      builder: (context, padding) => ListView(
        key: const ValueKey('account-menu'),
        padding: padding,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: UObjectRow(
              leading: PersonPhoto(url: me.avatarUrl, size: 40, initial: const Icon(AppIcons.circleUser, size: 40)),
              title: Text(me.displayName),
              subtitle: Text('${me.email} · ${roleLabel(l10n, me.role)}'),
            ),
          ),
          if (!me.emailVerified)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: UObjectRow(leading: const Icon(AppIcons.mailWarning), title: Text(l10n.emailNotVerified)),
            ),
          const TeacherApplicationNotice(margin: EdgeInsets.fromLTRB(16, 12, 16, 0)),
          for (final (title, all) in _groups) ...[
            if (all.any((s) => s != AccountSection.language || !systemLanguageOnly)) _GroupTitle(title(l10n)),
            for (final s in all.where((s) => s != AccountSection.language || !systemLanguageOnly))
              URow(
                key: ValueKey('account-${s.path}'),
                leading: Icon(s.icon),
                title: Text(s.label(l10n)),
                // The current choice at a glance, as settings lists show it.
                subtitle: switch (s) {
                  AccountSection.language => Text(languageLabel(l10n, ref.watch(languageProvider))),
                  AccountSection.appearance => Text(appearanceLabel(l10n, ref.watch(appearanceProvider))),
                  _ => null,
                },
                trailing: selected == null ? const Icon(AppIcons.chevronRight) : null,
                selected: s == selected,
                onTap: () => onOpen(s),
              ),
          ],
          const SizedBox(height: 12),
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
              onTap: () => unawaited(context.push(Routes.teacherFaq)),
            )
          else
            // D16: students get their own FAQ (joining, student number, SEB), not only teachers.
            URow(
              key: const ValueKey('account-student-faq'),
              leading: const Icon(AppIcons.info),
              title: Text(l10n.faqStudentTitle),
              onTap: () => _showStudentFaq(context),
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
            leading: Icon(startsOver ? AppIcons.rotateCcw : AppIcons.logOut),
            title: Text(startsOver ? l10n.demoStartOver : l10n.logout),
            onTap: () => ref.read(sessionProvider).logout(),
          ),
        ],
      ),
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
          const SizedBox(height: 12),
          UsernameSettings(key: ValueKey('username-${me.userId}'), me: me),
          if (me.showsTeacherApplication) ...[
            const SizedBox(height: 12),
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
          const SizedBox(height: 12),
          const ClassReminderSettingsSection(),
        ],
      ),
      AccountSection.calendar => CalendarFeedSettings(showTitle: showTitle),
      AccountSection.language => _LanguageChoices(showTitle: showTitle),
      AccountSection.appearance => _AppearanceChoices(showTitle: showTitle),
    };
    return PageInsets(
      width: PageWidth.settings,
      padding: const EdgeInsets.symmetric(vertical: 8).clearOfBottom(context),
      builder: (context, padding) => ListView(padding: padding, children: [body]),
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

String appearanceLabel(AppLocalizations l10n, AppearancePref p) => switch (p) {
  AppearancePref.system => l10n.languageSystem,
  AppearancePref.light => l10n.appearanceLight,
  AppearancePref.dark => l10n.appearanceDark,
};

/// D54: follow the system, or pin light / dark. The choice is kept on this device only and
/// applies at once (see AppearanceController).
class _AppearanceChoices extends ConsumerWidget {
  const _AppearanceChoices({required this.showTitle});
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(appearanceProvider);
    return Column(
      key: const ValueKey('appearance-choices'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.appearanceTitle, style: Theme.of(context).textTheme.titleMedium),
          ),
        for (final p in AppearancePref.values)
          URow(
            key: ValueKey('appearance-${p.name}'),
            leading: Icon(switch (p) {
              AppearancePref.system => AppIcons.contrast,
              AppearancePref.light => AppIcons.sun,
              AppearancePref.dark => AppIcons.moon,
            }),
            title: Text(appearanceLabel(l10n, p)),
            selected: p == current,
            trailing: p == current ? const Icon(AppIcons.check) : null,
            onTap: () => ref.read(appearanceProvider.notifier).set(p),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(l10n.appearanceHint, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// Signing out everywhere and deleting the account. Linked sign-in identities are managed in the UniAuth account
/// center, not here: with UniAuth accounts this links there (the server refuses it here:
/// `auth.errManagedByAccountCenter`); local accounts keep only UniCou's own sessions and deletion.
class _Security extends ConsumerWidget {
  const _Security();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final center = ref.watch(appConfigProvider).accountCenterUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (center.isNotEmpty) ...[_AccountCenter(url: center), const SizedBox(height: 12)],
        // Local accounts: shown where this device can make one (the browser).
        if (center.isEmpty && (ref.watch(passkeyAvailableProvider).value ?? false)) const PasskeysSection(onAdd: null),
        const McpConnectionsSection(),
        _LogoutAll(),
        const SizedBox(height: 12),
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
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(l10n.accountCenterIntro, style: theme.textTheme.bodyMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: UObjectRow(
            key: const ValueKey('account-center-manage'),
            leading: const Icon(AppIcons.circleUser),
            title: Text(l10n.accountCenterManage),
            onTap: () => openAccountPage(context, ref, url),
          ),
        ),
        PasskeysSection(onAdd: () => openAccountPage(context, ref, url)),
      ],
    );
  }
}

/// The account center's deletion section (`#danger`, UniAuth web/src/pages/account/index.astro), which it keeps
/// through its sign-in. The App Store asks for a link straight to the deletion, not to a page it is somewhere on.
String deleteAccountUrl(String center) => Uri.parse(center).replace(fragment: 'danger').toString();

/// The account center asks for its own confirmation; UniCou then anonymises its side (`account.deleted`).
class _DeleteInAccountCenter extends ConsumerWidget {
  const _DeleteInAccountCenter({required this.url});
  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final danger = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: UObjectRow(
        key: const ValueKey('account-center-delete'),
        leading: Icon(AppIcons.trash2, color: danger),
        title: Text(l10n.deleteAccountTitle, style: TextStyle(color: danger)),
        subtitle: Text(l10n.accountCenterDeleteHint),
        onTap: () async {
          // The app is not told when the account center deletes the account: note the intent for the clean-up.
          await ref.read(sessionProvider).deletionRequested();
          if (context.mounted) await openAccountPage(context, ref, deleteAccountUrl(url));
        },
      ),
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: UObjectRow(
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
        ),
        ErrorBanner(error: _error),
      ],
    );
  }
}

/// SDD §22.15: delete the account (asks twice: a confirm, then typing the confirmation word).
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
            content: UFormColumn(
              children: [
                Text(l10n.deleteAccountMessage),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: UObjectRow(
            key: const ValueKey('delete-account'),
            leading: Icon(AppIcons.trash2, color: danger),
            title: Text(l10n.deleteAccountTitle, style: TextStyle(color: danger)),
            subtitle: Text(l10n.deleteAccountHint),
            onTap: _delete,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ErrorBanner(error: _error),
        ),
      ],
    );
  }
}
