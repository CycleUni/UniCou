import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/l10n/locale.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../features/auth/account_page.dart' show roleLabel;
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'language_menu.dart';
import 'person_photo.dart';

/// The account's place on every top-level page: the end of the page's head. Large windows open [UserMenuButton];
/// smaller ones show the avatar alone, which opens the account page in one tap.
class AccountButton extends ConsumerWidget {
  const AccountButton({super.key, this.compact = false});

  /// The avatar without the name on large windows too (Home's crowded first line).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (WindowSize.of(context) == WindowSize.large) return UserMenuButton(compact: compact);
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    return UTappable(
      key: const ValueKey('account-button'),
      // Pushed over the shell: back returns to the page (and tab state) it was opened from.
      onTap: () {
        unawaited(context.push(Routes.me));
      },
      tooltip: AppLocalizations.of(context).accountTitle,
      excludeChildSemantics: true,
      semanticLabel: AppLocalizations.of(context).accountTitle,
      builder: (context, s) {
        final face = SizedBox.square(
          dimension: context.ui.minTarget,
          child: Center(
            child: _Avatar(name: _nameOf(me), photo: me.avatarUrl),
          ),
        );
        return s.contains(WidgetState.focused) ? UFocusRing(child: face) : face;
      },
    );
  }
}

String _nameOf(SignedIn me) => me.displayName.trim().isEmpty ? me.email : me.displayName.trim();

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.photo});
  final String name;
  final String? photo;
  static const _radius = 14.0;

  @override
  Widget build(BuildContext context) => PersonPhoto(
    url: photo,
    size: _radius * 2,
    initial: CircleAvatar(
      radius: _radius,
      // The initial sits in a fixed disc: it does not grow out of it with the text size.
      child: Text(
        name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase(),
        textScaler: TextScaler.noScaling,
        style: Theme.of(context).textTheme.labelMedium,
      ),
    ),
  );
}

/// Desktop top bar user menu: avatar and name; opens who-am-I, account settings, the language choice and
/// sign out. Nothing when nobody is signed in.
class UserMenuButton extends ConsumerWidget {
  const UserMenuButton({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authStateProvider);
    final startsOver = ref.read(sessionProvider).startsOver;
    if (me is! SignedIn) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final current = ref.watch(languageProvider);
    final name = _nameOf(me);
    return UMenuButton<VoidCallback>(
      key: const ValueKey('user-menu'),
      tooltip: name,
      onSelected: (action) => action(),
      items: [
        UMenuItem(value: () {}, enabled: false, label: '$name\n${me.email} · ${roleLabel(l10n, me.role)}'),
        UMenuItem(
          key: const ValueKey('user-menu-account'),
          value: () => unawaited(context.push(Routes.me)),
          icon: AppIcons.circleUser,
          label: l10n.accountTitle,
        ),
        for (final p in LanguagePref.values)
          UMenuItem<VoidCallback>(
            key: ValueKey('user-menu-language-${p.name}'),
            value: () => ref.read(languageProvider.notifier).set(p),
            selected: p == current,
            label: languageLabel(l10n, p),
          ),
        UMenuItem(
          key: const ValueKey('user-menu-logout'),
          value: () => ref.read(sessionProvider).logout(),
          icon: startsOver ? AppIcons.rotateCcw : AppIcons.logOut,
          label: startsOver ? l10n.demoStartOver : l10n.logout,
        ),
      ],
      child: compact
          ? SizedBox.square(
              dimension: context.ui.minTarget,
              child: Center(
                child: _Avatar(name: name, photo: me.avatarUrl),
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Avatar(name: name, photo: me.avatarUrl),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
                  ),
                  const Icon(AppIcons.chevronDown),
                ],
              ),
            ),
    );
  }
}
