import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/l10n/locale.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../features/auth/account_page.dart' show roleLabel;
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'language_menu.dart';

/// Desktop top bar user menu: avatar and name; opens who-am-I, account settings, the language choice and
/// sign out. Nothing when nobody is signed in.
class UserMenuButton extends ConsumerWidget {
  const UserMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(authStateProvider);
    if (me is! SignedIn) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final current = ref.watch(languageProvider);
    final name = me.displayName.trim().isEmpty ? me.email : me.displayName.trim();
    final initial = name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase();
    return UMenuButton<VoidCallback>(
      key: const ValueKey('user-menu'),
      tooltip: name,
      onSelected: (action) => action(),
      items: [
        UMenuItem(value: () {}, enabled: false, label: '$name\n${me.email} · ${roleLabel(l10n, me.role)}'),
        UMenuItem(
          key: const ValueKey('user-menu-account'),
          value: () => context.go(Routes.me),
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
          icon: AppIcons.logOut,
          label: l10n.logout,
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(radius: 14, child: Text(initial, style: theme.textTheme.labelMedium)),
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
