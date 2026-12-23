import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/update_views.dart';

/// A question ([UpdateNeeded.new]) or a whole activity ([UpdateNeeded.activity]) of a kind added after this App was built
/// (SDD §22.53.4, §22.79): say so and offer the update, never a text box that cannot be right.
class UpdateNeeded extends StatelessWidget {
  const UpdateNeeded({super.key}) : _activity = false;
  const UpdateNeeded.activity({super.key}) : _activity = true;
  final bool _activity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UObjectCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(AppIcons.info),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_activity ? l10n.actKindNeedsUpdate : l10n.itemTypeNeedsUpdate),
                // Not in the middle of a paper: leaving for the store is the student's own decision there.
                if (_activity) const Padding(padding: EdgeInsets.only(top: 12), child: GetNewestAppButton(compact: true)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
