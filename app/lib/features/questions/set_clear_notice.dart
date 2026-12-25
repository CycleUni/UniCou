import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Says when a set nobody opens is removed; nothing while it is not about to be.
class SetClearNotice extends StatelessWidget {
  const SetClearNotice({super.key, required this.clearAt});

  /// Epoch ms.
  final int? clearAt;

  @override
  Widget build(BuildContext context) {
    final at = clearAt;
    if (at == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        l10n.qsetClearNotice(dateText(l10n, taipeiTime(at))),
        key: const ValueKey('qset-clear-notice'),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.appColors.muted),
      ),
    );
  }
}
