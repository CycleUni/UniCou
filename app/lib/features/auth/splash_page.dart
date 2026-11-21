import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../shared/widgets/error_view.dart';

/// Runs the session bootstrap (M1-F02). The router leaves this page once the auth state is known;
/// an outage shows a retry instead of pretending the user is signed out.
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() => _error = null);
    try {
      await ref.read(sessionProvider).bootstrap();
    } on Object catch (e) {
      if (mounted) setState(() => _error = ApiClient.errorOf(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _error == null
          ? const Center(child: CircularProgressIndicator())
          : ErrorView(error: _error!, onRetry: _run, describe: ErrorCodeMapper.describe),
    );
  }
}
