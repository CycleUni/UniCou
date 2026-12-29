import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/update/app_updates.dart';
import '../../features/outbox/outbox.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'app_update_dialog.dart';
import 'empty_view.dart';

/// Gets the newest App (SDD §22.79): the web page reloads; Android runs Google Play's full-screen update, or opens the
/// store page when Play cannot; iOS opens the store page.
Future<void> getNewestApp(WidgetRef ref) async {
  final updater = ref.read(appUpdaterProvider);
  if (updater.web) return updater.reload();
  if (await ref.read(appUpdatesProvider.notifier).updateNow()) return;
  final store = updater.storeUrl.isEmpty ? null : Uri.tryParse(updater.storeUrl);
  if (store != null) await updater.open(store);
}

/// "Update" / "Reload"; nothing on a phone without a store page to open.
class GetNewestAppButton extends ConsumerWidget {
  const GetNewestAppButton({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final updater = ref.watch(appUpdaterProvider);
    if (!updater.web && updater.storeUrl.isEmpty) return const SizedBox.shrink();
    return UButton(
      key: const ValueKey('get-newest-app'),
      compact: compact,
      icon: updater.web ? AppIcons.refreshCw : AppIcons.download,
      onPressed: () => unawaited(getNewestApp(ref)),
      label: Text(updater.web ? l10n.appUpdateReload : l10n.updateNow),
    );
  }
}

/// A link or notification to a page this version does not have: update, or go Home (the link may simply be wrong).
class UpdateNeededPage extends ConsumerWidget {
  const UpdateNeededPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final web = ref.watch(appUpdaterProvider).web;
    return UPage(
      key: const ValueKey('update-needed'),
      title: Text(l10n.updateNeededTitle),
      showTitle: false,
      body: EmptyView(
        kind: EmptyKind.notFound,
        icon: web ? AppIcons.refreshCw : AppIcons.download,
        message: web ? l10n.updateNeededWebMessage : l10n.updateNeededMessage,
        hint: l10n.updateNeededHint,
        action: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const GetNewestAppButton(),
            UButton.secondary(
              key: const ValueKey('update-needed-home'),
              onPressed: () => context.go(Routes.home),
              label: Text(l10n.updateGoHome),
            ),
          ],
        ),
      ),
    );
  }
}

/// Above the App: the server no longer supports this version. It can be put off for this run, so nobody is locked out
/// of a class or an exam; what the server really refuses still answers 426 on its own.
class UpdateRequiredGate extends ConsumerStatefulWidget {
  const UpdateRequiredGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<UpdateRequiredGate> createState() => _UpdateRequiredGateState();
}

class _UpdateRequiredGateState extends ConsumerState<UpdateRequiredGate> {
  bool _continued = false;

  @override
  Widget build(BuildContext context) {
    final required = ref.watch(appUpdatesProvider.select((s) => s.required));
    if (!required || _continued) return widget.child;
    final l10n = AppLocalizations.of(context);
    final web = ref.watch(appUpdaterProvider).web;
    return UPage(
      key: const ValueKey('update-required'),
      body: EmptyView(
        icon: web ? AppIcons.refreshCw : AppIcons.download,
        message: web ? l10n.updateRequiredWebMessage : l10n.updateRequiredMessage,
        hint: l10n.appUpdateMinVersion(ref.watch(appConfigProvider).minAppVersion ?? ''),
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GetNewestAppButton(),
            const SizedBox(height: 8),
            UButton.quiet(
              key: const ValueKey('update-required-continue'),
              onPressed: () => setState(() => _continued = true),
              label: Text(l10n.updateContinue),
            ),
          ],
        ),
      ),
    );
  }
}

/// "A new version is ready" (Google Play) or "Version x is available" (App Store): a notice on the top-level pages only.
/// Course pages, class, exams, check-in and every dialog open above those, so it is never seen there; nor while
/// something is still owed to the server.
class UpdateReadyBar extends ConsumerWidget {
  const UpdateReadyBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ready = ref.watch(appUpdatesProvider.select((s) => s.ready));
    final store = ref.watch(appStoreNoticeProvider);
    final calm = ref.watch(outboxProvider.select((m) => m.isEmpty));
    final l10n = AppLocalizations.of(context);
    return UNoticeDock(
      notice: !calm
          ? null
          : ready
          ? UNotice(
              key: const ValueKey('update-ready'),
              icon: AppIcons.refreshCw,
              liveRegion: true,
              message: Text(l10n.updateReady),
              actions: [
                UButton.quiet(
                  key: const ValueKey('update-later'),
                  compact: true,
                  onPressed: () => ref.read(appUpdatesProvider.notifier).later(),
                  label: Text(l10n.appUpdateLater),
                ),
                UButton.quiet(
                  key: const ValueKey('update-restart'),
                  compact: true,
                  onPressed: () => unawaited(ref.read(appUpdatesProvider.notifier).restart()),
                  label: Text(l10n.updateRestart),
                ),
              ],
            )
          : store == null
          ? null
          : UNotice(
              key: const ValueKey('update-available'),
              icon: AppIcons.download,
              liveRegion: true,
              message: Text(l10n.updateAvailable(store)),
              actions: [
                UButton.quiet(
                  key: const ValueKey('update-store-later'),
                  compact: true,
                  onPressed: () => unawaited(ref.read(appStoreNoticeProvider.notifier).dismiss()),
                  label: Text(l10n.appUpdateLater),
                ),
                UButton.quiet(
                  key: const ValueKey('update-store-open'),
                  compact: true,
                  onPressed: () => unawaited(_openStore(ref)),
                  label: Text(l10n.updateNow),
                ),
              ],
            ),
      child: child,
    );
  }

  Future<void> _openStore(WidgetRef ref) async {
    await ref.read(appUpdatesProvider.notifier).savePage();
    unawaited(ref.read(appStoreNoticeProvider.notifier).dismiss());
    await getNewestApp(ref);
  }
}
