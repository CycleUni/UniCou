import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'seb_lock.dart';

/// [sebQuitPath]: SEB quits before this page loads when it is the quit URL of its settings. When it is not (a
/// teacher's template with its own), the student is told to close SEB, and can go back to the exam.
class SebLeavePage extends ConsumerWidget {
  const SebLeavePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final exam = ref.watch(sebLockProvider)?.examPath;
    return UPage(
      key: const ValueKey('seb-leave-page'),
      automaticallyImplyLeading: false,
      title: Text(l10n.sebLeavePageTitle),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.sebLeavePageBody, style: theme.textTheme.bodyLarge, textAlign: TextAlign.center),
                if (exam != null) ...[
                  const SizedBox(height: 24),
                  UButton.secondary(
                    key: const ValueKey('seb-leave-back'),
                    onPressed: () => context.go(exam),
                    label: Text(l10n.sebLeaveBackToExam),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
