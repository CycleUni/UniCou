/// "No third-party AI models" on the course settings page, with where the data goes (SDD §22.44). The badge claims only
/// what the code shows: UniCou calls no AI model service. Other third parties are named in the dialog; the full list is
/// the school review pack (api/src/services/admin/trustPack.ts).
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/analytics/analytics.dart';
import '../../core/config/env.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The analytics services this build actually loads (web only).
final analyticsNamesProvider = Provider<List<String>>((ref) {
  return [
    if (ref.watch(analyticsProvider) is! NoAnalytics) ...[
      if (Env.gaMeasurementId.isNotEmpty) 'Google Analytics',
      if (Env.clarityProjectId.isNotEmpty) 'Microsoft Clarity',
    ],
    if (kIsWeb && Env.cloudflareAnalytics) 'Cloudflare Web Analytics',
  ];
});

class DataBadge extends ConsumerWidget {
  const DataBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: UButton.quiet(
        key: const ValueKey('data-badge'),
        icon: AppIcons.shieldCheck,
        label: Text(l10n.dataBadge),
        onPressed: () {
          final analytics = ref.read(analyticsNamesProvider);
          showUDialog<void>(
            context: context,
            builder: (context) => UDialog(
              title: Text(l10n.dataDialogTitle),
              scrollable: true,
              content: Column(
                key: const ValueKey('data-dialog'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.dataDialogNoAi),
                  const SizedBox(height: 12),
                  Text(l10n.dataDialogHosting),
                  if (analytics.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(l10n.dataDialogAnalytics(analytics.join(l10n.listSeparator))),
                  ],
                  const SizedBox(height: 12),
                  Text(l10n.dataDialogPack),
                ],
              ),
              actions: [UButton(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.dataDialogClose))],
            ),
          );
        },
      ),
    );
  }
}
