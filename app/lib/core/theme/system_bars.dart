import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Android 10 to 14: the app draws behind the system's navigation too, as it always does from Android 15 on.
Future<void> drawBehindSystemBars() async {
  if (_android) await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}

/// Android's navigation (buttons or the gesture line) lies clear over the page: without this the system puts a pale band behind
/// the three buttons. Their shade follows the app's theme, which may not be the system's. Goes around everything else; a page's own
/// app bar still decides about the status bar.
class ClearSystemNavigation extends StatelessWidget {
  const ClearSystemNavigation({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // No inset: the page ends above the navigation (before Android 10), and the system's own colours belong together.
    final behind = MediaQuery.viewPaddingOf(context);
    final clear = _android && (behind.bottom > 0 || behind.left > 0 || behind.right > 0);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: clear
          ? SystemUiOverlayStyle(
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness: Theme.of(context).brightness == Brightness.dark ? Brightness.light : Brightness.dark,
            )
          : const SystemUiOverlayStyle(),
      child: child,
    );
  }
}
