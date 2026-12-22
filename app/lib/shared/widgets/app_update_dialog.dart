import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/env.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'page_reload_stub.dart' if (dart.library.js_interop) 'page_reload_web.dart';

/// How this build gets a newer App (SDD §22.32.5): the Web reloads (the Worker serves the newest build); iOS / Android
/// open their store page when one is configured. Overridden in tests.
class AppUpdater {
  const AppUpdater({required this.web, this.storeUrl = '', this.reload = reloadPage, this.open = _launch});

  /// This build's way: Web, or the store of the platform.
  factory AppUpdater.current() => AppUpdater(
    web: kIsWeb,
    storeUrl: switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => Env.appStoreUrl,
      TargetPlatform.android => Env.playStoreUrl,
      _ => '',
    },
  );

  final bool web;

  /// Empty: no store page configured (the notice only asks to update).
  final String storeUrl;
  final void Function() reload;
  final Future<void> Function(Uri) open;

  static Future<void> _launch(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

final appUpdaterProvider = Provider<AppUpdater>((ref) => AppUpdater.current());

/// 426 `exam.errAppUpdateRequired`: this exam needs a newer App. Web: reload; native: the store page (when set).
Future<void> showAppUpdateDialog(BuildContext context, WidgetRef ref, {String? minVersion}) {
  final updater = ref.read(appUpdaterProvider);
  return showUDialog<void>(
    context: context,
    builder: (context) => AppUpdateDialog(updater: updater, minVersion: minVersion),
  );
}

class AppUpdateDialog extends StatelessWidget {
  const AppUpdateDialog({super.key, required this.updater, this.minVersion});
  final AppUpdater updater;
  final String? minVersion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final store = updater.storeUrl.isEmpty ? null : Uri.tryParse(updater.storeUrl);
    return UDialog(
      key: const ValueKey('app-update-dialog'),
      title: Text(l10n.appUpdateTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(updater.web ? l10n.appUpdateWebMessage : l10n.appUpdateMessage),
          if (minVersion != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.appUpdateMinVersion(minVersion!),
                key: const ValueKey('app-update-min'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
        ],
      ),
      actions: [
        UButton.quiet(
          key: const ValueKey('app-update-later'),
          onPressed: () => Navigator.of(context).pop(),
          label: Text(l10n.appUpdateLater),
        ),
        if (updater.web)
          UButton(
            key: const ValueKey('app-update-reload'),
            onPressed: () {
              Navigator.of(context).pop();
              updater.reload();
            },
            icon: AppIcons.refreshCw,
            label: Text(l10n.appUpdateReload),
          )
        else if (store != null)
          UButton(
            key: const ValueKey('app-update-store'),
            onPressed: () {
              Navigator.of(context).pop();
              updater.open(store);
            },
            icon: AppIcons.download,
            label: Text(l10n.appUpdateStore),
          ),
      ],
    );
  }
}
