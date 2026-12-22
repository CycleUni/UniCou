import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'app_error.dart';
import 'error_messages.g.dart';

/// Backend code → message (SDD §16.9): `attendance.errClosed` → ARB key `err_attendance_errClosed`.
/// Unknown codes fall back to the generic message; the request id is shown alongside by ErrorView.
class ErrorCodeMapper {
  const ErrorCodeMapper._();

  static String arbKey(String code) => 'err_${code.replaceAll('.', '_')}';

  static String message(AppLocalizations l10n, String code) => knownMessage(l10n, code) ?? l10n.errorGeneric;

  /// The localized message for [code], or null when the code is unknown to this build.
  /// Callers showing an unknown code keep the raw code visible (and copyable) for support.
  static String? knownMessage(AppLocalizations l10n, String code) => errorMessageFor(l10n, arbKey(code));

  static bool isKnown(AppLocalizations l10n, String code) => knownMessage(l10n, code) != null;

  static String validationKey(String key) => 'v_${key.replaceAll('.', '_')}';

  /// `fields` value (a zod i18n key such as `auth.validation.passwordTooShort`) → message.
  static String field(AppLocalizations l10n, String key) => validationMessageFor(l10n, validationKey(key)) ?? l10n.validationGeneric;

  /// The message for [name] in a `common.errValidation` error, or null when that field is fine.
  static String? fieldError(AppLocalizations l10n, Object? error, String name) {
    if (error is! AppError) return null;
    final key = error.fields[name];
    return key == null ? null : field(l10n, key);
  }

  /// For ErrorView / AsyncView `describe` callbacks.
  static String describe(BuildContext context, Object error) {
    final l10n = AppLocalizations.of(context);
    return error is AppError ? message(l10n, error.code) : l10n.errorGeneric;
  }

  /// D53 support detail shown under the message (ErrorBanner / ErrorView / error toast, the D23
  /// mechanism): the raw code when this build does not know it, and the request id when the
  /// server sent one. Null when there is nothing to add.
  static String? supportDetail(AppLocalizations l10n, Object? error) {
    if (error is! AppError) return null;
    final lines = [
      if (!isKnown(l10n, error.code)) l10n.toastErrorCode(error.code),
      if (error.requestId != null) l10n.errorRequestId(error.requestId!),
    ];
    return lines.isEmpty ? null : lines.join('\n');
  }
}
