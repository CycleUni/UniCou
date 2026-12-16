import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/safe_launch.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Opens a page of the shared account center (UniAuth) in the browser; false = it was not opened. The address comes
/// from `GET /config`, so only https is allowed. Overridden in tests.
final openAccountPageProvider = Provider<Future<bool> Function(String url)>(
  (ref) =>
      (url) => launchAllowed(url, schemes: const {'https'}),
);

/// [openAccountPageProvider], saying so when the page did not open.
Future<void> openAccountPage(BuildContext context, WidgetRef ref, String url) async {
  var opened = false;
  try {
    opened = await ref.read(openAccountPageProvider)(url);
  } on Object {
    opened = false;
  }
  if (!opened && context.mounted) showToast(context, AppLocalizations.of(context).linkOpenFailed);
}
