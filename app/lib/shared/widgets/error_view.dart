import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../l10n/gen/app_localizations.dart';

/// Translated message, retry, and a copyable request id for support (SDD §16.10).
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
    final requestId = error is AppError ? (error as AppError).requestId : null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            if (requestId != null) ...[
              const SizedBox(height: 8),
              SelectableText(l10n.requestIdLabel(requestId), style: theme.textTheme.bodySmall),
              TextButton.icon(
                icon: const Icon(Icons.copy, size: 16),
                label: Text(l10n.copied),
                onPressed: () => Clipboard.setData(ClipboardData(text: requestId)),
              ),
            ],
            if (onRetry != null) ...[const SizedBox(height: 16), FilledButton(onPressed: onRetry, child: Text(l10n.retry))],
          ],
        ),
      ),
    );
  }
}
