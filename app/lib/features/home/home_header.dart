import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import 'home_labels.dart';
import 'home_models.dart';

/// Top of the home page: date and weekday (Taipei), a time-of-day greeting with the user's name and a
/// one-line summary of the day. Announced as the page title for screen readers.
class HomeHeader extends ConsumerWidget {
  const HomeHeader({super.key, required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = taipeiTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs);
    final auth = ref.watch(authStateProvider);
    final name = auth is SignedIn ? auth.displayName : '';
    final evening = homeGreeting(l10n, now) == l10n.homeGreetingEvening;
    return Semantics(
      key: const ValueKey('home-header'),
      header: true,
      namesRoute: true,
      label: l10n.homeTitle,
      explicitChildNodes: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  homeDateLine(l10n, now),
                  key: const ValueKey('home-date'),
                  style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  homeGreetingLine(l10n, now, name),
                  key: const ValueKey('home-greeting'),
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
                ),
                const SizedBox(height: 8),
                Text(
                  homeSummaryLine(l10n, summary),
                  key: const ValueKey('home-summary'),
                  style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          ExcludeSemantics(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: scheme.tertiaryContainer, shape: BoxShape.circle),
              child: Icon(evening ? Icons.nightlight_outlined : Icons.wb_sunny_outlined, color: scheme.onTertiaryContainer, size: 28),
            ),
          ),
        ],
      ),
    );
  }
}
