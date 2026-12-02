import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'auth_repository.dart';

/// `/verify-email#token=…` from the verification mail. Reachable signed in or out.
class VerifyEmailPage extends ConsumerStatefulWidget {
  const VerifyEmailPage({super.key, required this.token});

  final String? token;

  @override
  ConsumerState<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends ConsumerState<VerifyEmailPage> {
  bool _busy = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _verify();
  }

  Future<void> _verify() async {
    final token = widget.token;
    if (token == null) {
      setState(() => _busy = false);
      return;
    }
    try {
      await ref.read(authRepositoryProvider).verifyEmail(token);
    } on Object catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final signedIn = ref.watch(authStateProvider) is SignedIn;
    final Widget body;
    if (_busy) {
      body = const Center(child: USpinner());
    } else if (widget.token == null) {
      body = Text(l10n.linkMissingToken, key: const ValueKey('verify-error'));
    } else if (_error != null) {
      body = Text(ErrorCodeMapper.describe(context, _error!), key: const ValueKey('verify-error'));
    } else {
      body = Text(l10n.verifyEmailDone, key: const ValueKey('verify-done'));
    }
    return FormCard(
      title: l10n.verifyEmailTitle,
      children: [
        body,
        const SizedBox(height: 16),
        if (!_busy)
          UButton(
            onPressed: () => context.go(signedIn ? Routes.home : Routes.login),
            label: Text(signedIn ? l10n.goCourses : l10n.goLogin),
          ),
      ],
    );
  }
}
