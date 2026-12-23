import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// The page stopped updating itself (SDD §22.78: automatic reads end): says so, with a button that starts again.
class UpdatesStopped extends StatelessWidget {
  const UpdatesStopped({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      liveRegion: true,
      child: Wrap(
        key: const ValueKey('updates-stopped'),
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.autoUpdateStopped, style: Theme.of(context).textTheme.bodyMedium),
          UButton.secondary(key: const ValueKey('updates-retry'), onPressed: onRetry, icon: AppIcons.refreshCw, label: Text(l10n.retry)),
        ],
      ),
    );
  }
}
