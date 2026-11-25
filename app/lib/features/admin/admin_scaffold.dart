import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/layout/adaptive_scaffold.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';

/// Frame for the admin pages: users / audit / platform period table as destinations (drawer on large screens, SDD §16.5).
/// School staff (`admin_scope = school`) only get the users page; audit and the platform default periods are platform-only.
class AdminScaffold extends ConsumerWidget {
  const AdminScaffold({super.key, required this.selected, required this.body});

  /// Index in the full destination list: 0 users, 1 audit, 2 periods.
  final int selected;
  final Widget body;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final platform = me is! SignedIn || me.isPlatformAdmin;
    final all = [
      (Routes.adminUsers, AdaptiveDestination(icon: Icons.manage_accounts_outlined, label: l10n.adminUsers)),
      (Routes.adminAudit, AdaptiveDestination(icon: Icons.receipt_long_outlined, label: l10n.adminAudit)),
      (Routes.adminPeriods, AdaptiveDestination(icon: Icons.schedule_outlined, label: l10n.adminPeriods)),
    ];
    final shown = platform ? all : all.sublist(0, 1);
    return AdaptiveScaffold(
      leading: BackButton(key: const ValueKey('admin-back'), onPressed: () => context.go(Routes.me)),
      title: Text(l10n.adminTitle),
      selectedIndex: selected.clamp(0, shown.length - 1),
      onDestinationSelected: (i) => context.go(shown[i].$1),
      destinations: [for (final d in shown) d.$2],
      body: body,
    );
  }
}
