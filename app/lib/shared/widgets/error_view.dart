import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Translated message and retry (SDD §16.10).
/// [describe] maps an error to text; ErrorCodeMapper (M0-F04) provides the default.
class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.error, this.onRetry, this.describe});

  final Object error;
  final VoidCallback? onRetry;
  final String Function(BuildContext, Object)? describe;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final message = describe?.call(context, error) ?? l10n.errorGeneric;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.circleAlert, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            if (onRetry != null) ...[const SizedBox(height: 16), UButton(onPressed: onRetry, label: Text(l10n.retry))],
          ],
        ),
      ),
    );
  }
}
