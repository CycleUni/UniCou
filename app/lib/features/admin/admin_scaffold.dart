import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/adaptive_scaffold.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';

/// Frame for the admin pages: users / audit / school period table as destinations (drawer on large screens, SDD §16.5).
class AdminScaffold extends StatelessWidget {
  const AdminScaffold({super.key, required this.selected, required this.body});
  final int selected;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AdaptiveScaffold(
      leading: BackButton(key: const ValueKey('admin-back'), onPressed: () => context.go(Routes.me)),
      title: Text(l10n.adminTitle),
      selectedIndex: selected,
      onDestinationSelected: (i) => context.go(const [Routes.adminUsers, Routes.adminAudit, Routes.adminPeriods][i]),
      destinations: [
        AdaptiveDestination(icon: Icons.manage_accounts_outlined, label: l10n.adminUsers),
        AdaptiveDestination(icon: Icons.receipt_long_outlined, label: l10n.adminAudit),
        AdaptiveDestination(icon: Icons.schedule_outlined, label: l10n.adminPeriods),
      ],
      body: body,
    );
  }
}
