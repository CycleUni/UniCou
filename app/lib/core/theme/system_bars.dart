import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Android 10 to 14: the app draws behind the system's navigation too, as it always does from Android 15 on.
Future<void> drawBehindSystemBars() async {
  if (_android) await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}

/// The system's own bars over the page, in the shade of the app's theme, which may not be the system's.
///
/// Status bar: the clock and the battery stay readable on a page without an app bar (the login page), also when the theme
/// changes while the app is open; the system keeps the last shade it was given. A page's own app bar still decides.
///
/// Android's navigation (buttons or the gesture line) lies clear over the page: without this the system puts a pale band
/// behind the three buttons. Goes around everything else.
class SystemBars extends StatelessWidget {
  const SystemBars({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ground = Theme.of(context).brightness;
    final icons = ground == Brightness.dark ? Brightness.light : Brightness.dark;
    // No inset: the page ends above the navigation (before Android 10), and the system's own colours belong together.
    final behind = MediaQuery.viewPaddingOf(context);
    final clear = _android && (behind.bottom > 0 || behind.left > 0 || behind.right > 0);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarBrightness: ground, // iOS
        statusBarIconBrightness: icons, // Android
        systemNavigationBarColor: clear ? Colors.transparent : null,
        systemNavigationBarContrastEnforced: clear ? false : null,
        systemNavigationBarIconBrightness: clear ? icons : null,
      ),
      child: child,
    );
  }
}
