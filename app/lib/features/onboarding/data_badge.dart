/// "No third-party AI models" on the course settings page; it opens the help centre's page on where the data goes (SDD
/// §22.44). The badge claims only what the code shows: UniCou calls no AI model service. The full list of third parties
/// is the school review pack (api/src/services/admin/trustPack.ts).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';

class DataBadge extends ConsumerWidget {
  const DataBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Align(
    alignment: Alignment.centerLeft,
    child: UButton.quiet(
      key: const ValueKey('data-badge'),
      icon: AppIcons.shieldCheck,
      label: Text(AppLocalizations.of(context).dataBadge),
      onPressed: () => HelpPage.studentData.open(context, ref),
    ),
  );
}
