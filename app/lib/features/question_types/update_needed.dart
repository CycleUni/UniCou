import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// A question of a type added after this App was built (SDD §22.53.4): say so, never a text box that cannot be right.
class UpdateNeeded extends StatelessWidget {
  const UpdateNeeded({super.key});

  @override
  Widget build(BuildContext context) => UObjectCard(
    padding: const EdgeInsets.all(16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(AppIcons.info),
        const SizedBox(width: 12),
        Expanded(child: Text(AppLocalizations.of(context).itemTypeNeedsUpdate)),
      ],
    ),
  );
}
