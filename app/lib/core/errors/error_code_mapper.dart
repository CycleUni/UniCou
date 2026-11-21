import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'app_error.dart';
import 'error_messages.g.dart';

/// Backend code → message (SDD §16.9): `attendance.errClosed` → ARB key `err_attendance_errClosed`.
/// Unknown codes fall back to the generic message; the request id is shown alongside by ErrorView.
class ErrorCodeMapper {
  const ErrorCodeMapper._();

  static String arbKey(String code) => 'err_${code.replaceAll('.', '_')}';

  static String message(AppLocalizations l10n, String code) => errorMessageFor(l10n, arbKey(code)) ?? l10n.errorGeneric;

  /// For ErrorView / AsyncView `describe` callbacks.
  static String describe(BuildContext context, Object error) {
    final l10n = AppLocalizations.of(context);
    return error is AppError ? message(l10n, error.code) : l10n.errorGeneric;
  }
}
