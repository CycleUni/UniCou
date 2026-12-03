import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Yes/no dialog; resolves to true only on the confirm button.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  bool destructive = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showUDialog<bool>(
    context: context,
    builder: (context) => UDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('confirm-ok'),
          variant: destructive ? UButtonVariant.danger : UButtonVariant.primary,
          onPressed: () => Navigator.of(context).pop(true),
          label: Text(confirmLabel ?? l10n.confirm),
        ),
      ],
    ),
  );
  return ok ?? false;
}
