import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/location.dart';
import '../../l10n/gen/app_localizations.dart';

/// What went wrong with location and how to fix it (S-ATT-02: guide the user to settings).
class LocationProblemText extends ConsumerWidget {
  const LocationProblemText({super.key, required this.problem});
  final LocationProblem problem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = switch (problem) {
      LocationProblem.serviceDisabled => l10n.locServiceDisabled,
      LocationProblem.denied => l10n.locDenied,
      LocationProblem.deniedForever => l10n.locDeniedForever,
      LocationProblem.unavailable => l10n.locUnavailable,
    };
    return Container(
      key: const ValueKey('location-problem'),
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: TextStyle(color: scheme.onErrorContainer)),
          if (problem == LocationProblem.deniedForever || problem == LocationProblem.serviceDisabled)
            TextButton(
              onPressed: () async {
                final opened = await ref.read(locationServiceProvider).openSettings();
                if (!opened && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.locOpenBrowserSettings)));
                }
              },
              child: Text(l10n.locOpenSettings),
            ),
        ],
      ),
    );
  }
}
