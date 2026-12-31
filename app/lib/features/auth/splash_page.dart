import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/platform/capabilities.dart';
import '../../core/routing/first_page.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';

/// Runs the session bootstrap (M1-F02). The router leaves this page once the auth state is known;
/// an outage shows a retry instead of pretending the user is signed out.
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key, this.holdLaunchScreen = kIsWeb});

  /// Web: the page's own launch screen stays until the first real page is ready.
  final bool holdLaunchScreen;

  /// Phones: long enough to read a saved account from storage, so the spinner does not flash before the first page. A start
  /// that has to ask the server shows the spinner after it.
  static const phoneHold = Duration(milliseconds: 300);

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.holdLaunchScreen) {
      FirstPage.holdLaunchScreen();
    } else if (ref.read(platformCapabilitiesProvider).isMobileApp) {
      FirstPage.holdLaunchScreen(longest: SplashPage.phoneHold);
    }
    _run();
  }

  Future<void> _run() async {
    setState(() => _error = null);
    try {
      await ref.read(sessionProvider).bootstrap();
    } on Object catch (e) {
      FirstPage.releaseLaunchScreen();
      if (mounted) setState(() => _error = ApiClient.errorOf(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return UPage(
      body: _error == null ? const Center(child: USpinner()) : ErrorView(error: _error!, onRetry: _run, describe: ErrorCodeMapper.describe),
    );
  }
}
