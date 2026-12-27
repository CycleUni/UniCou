import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/providers.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Translated message and retry (SDD §16.10).
/// [describe] maps an error to text; ErrorCodeMapper (M0-F04) provides the default.
///
/// "Please sign in" (`common.errUnauthorized`) gets a way to sign in instead of a retry that cannot work: with a
/// session held it ends it (the app goes to sign-in, as after any ended session); without one it opens sign-in.
/// "Not allowed" (`common.errForbidden`) gets no retry either: asking again answers the same.
class ErrorView extends ConsumerWidget {
  const ErrorView({super.key, required this.error, this.onRetry, this.describe, this.subject});

  final Object error;
  final VoidCallback? onRetry;
  final String Function(BuildContext, Object)? describe;

  /// What could not be read, above the message: for a page that shows no title of its own (`UPage.showTitle`).
  final String? subject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final message = describe?.call(context, error) ?? l10n.errorGeneric;
    final needsSignIn = error is AppError && (error as AppError).code == 'common.errUnauthorized';
    final forbidden = error is AppError && (error as AppError).code == 'common.errForbidden';
    return Center(
      child: UFitScroll(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(needsSignIn ? AppIcons.lock : AppIcons.circleAlert, size: 48, color: needsSignIn ? null : theme.colorScheme.error),
            const SizedBox(height: 12),
            if (subject case final s?) ...[
              Text(s, key: const ValueKey('error-subject'), textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
            ],
            Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            // D53: unknown-code / request-id detail for support, selectable so it can be copied.
            if (ErrorCodeMapper.supportDetail(l10n, error) case final detail?) ...[
              const SizedBox(height: 8),
              USelectableText(detail, key: const ValueKey('error-detail'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
            ],
            if (needsSignIn) ...[
              const SizedBox(height: 16),
              UButton(
                key: const ValueKey('error-sign-in'),
                onPressed: () =>
                    ref.read(authStateProvider) is SignedIn ? ref.read(sessionEndedProvider.notifier).signal() : context.go(Routes.login),
                label: Text(l10n.errorGoSignIn),
              ),
            ] else if (onRetry != null && !forbidden) ...[
              const SizedBox(height: 16),
              UButton(onPressed: onRetry, label: Text(l10n.retry)),
            ],
          ],
        ),
      ),
    );
  }
}
