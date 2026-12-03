import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';

/// `/consent`: the current Terms of Service and Privacy Policy, after the first sign-in and whenever their version
/// changes. Nothing else opens until they are accepted (`POST /me/terms`); signing out is the other way on. Success
/// needs no navigation: the router leaves this page once the account has accepted.
class ConsentPage extends ConsumerStatefulWidget {
  const ConsentPage({super.key});

  @override
  ConsumerState<ConsentPage> createState() => _ConsentPageState();
}

class _ConsentPageState extends ConsumerState<ConsentPage> {
  bool _busy = false;
  Object? _error;

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).acceptTerms();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FormCard(
      title: l10n.consentTitle,
      children: [
        const LegalLinks(),
        const SizedBox(height: 16),
        ErrorBanner(error: _error),
        const SizedBox(height: 12),
        SubmitButton(key: const ValueKey('consent-accept'), label: l10n.consentAgree, busy: _busy, onPressed: _accept),
        const SizedBox(height: 8),
        UButton.quiet(
          key: const ValueKey('consent-logout'),
          onPressed: _busy ? null : () => ref.read(sessionProvider).logout(),
          label: Text(l10n.logout),
          expand: true,
        ),
      ],
    );
  }
}
