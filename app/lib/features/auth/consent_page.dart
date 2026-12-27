import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';

/// `/consent` (SDD §16.6): the Terms of Service / Privacy Policy changed since this account accepted them. The user
/// stays signed in and either agrees (`POST /me/terms`) or signs out. The router keeps a signed-in account here until
/// it has accepted, and moves on (to `from` or /home) once it has.
class ConsentPage extends ConsumerStatefulWidget {
  const ConsentPage({super.key});

  @override
  ConsumerState<ConsentPage> createState() => _ConsentPageState();
}

class _ConsentPageState extends ConsumerState<ConsentPage> {
  bool _busy = false;
  bool _signingOut = false;
  Object? _error;

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Accepted: the auth state changes and the router leaves this page.
      await ref.read(sessionProvider).acceptTerms();
    } on Object catch (e) {
      // `auth.errTermsOutdated`: the session re-read the account, so the user agrees to the new version next time.
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    setState(() => _signingOut = true);
    await ref.read(sessionProvider).logout();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(appConfigProvider);
    final open = ref.watch(openLegalDocumentProvider);
    return FormCard(
      title: l10n.consentTitle,
      children: [
        Text(l10n.consentBody, key: const ValueKey('consent-body')),
        const SizedBox(height: 12),
        for (final d in [LegalDocument.terms, LegalDocument.privacy])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: UObjectRow(
              key: ValueKey('consent-${d.name}'),
              leading: const Icon(AppIcons.fileText),
              title: Text(d.label(l10n)),
              trailing: const Icon(AppIcons.chevronRight),
              onTap: () => open(context, d.url(context, config), d.label(l10n)),
            ),
          ),
        // Always shown: a page that fails inside a browser tab or frame cannot be detected from here.
        USelectableText(
          config.supportEmail.isEmpty ? l10n.legalHelpNoContact : l10n.legalHelp(config.supportEmail),
          key: const ValueKey('consent-help'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[ErrorBanner(error: _error), const SizedBox(height: 12)],
        UButton(
          key: const ValueKey('consent-accept'),
          onPressed: _busy || _signingOut ? null : _accept,
          busy: _busy,
          label: Text(l10n.consentAccept),
        ),
        const SizedBox(height: 8),
        UButton.quiet(
          key: const ValueKey('consent-logout'),
          onPressed: _busy || _signingOut ? null : _logout,
          busy: _signingOut,
          label: Text(l10n.logout),
        ),
      ],
    );
  }
}
