import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'open_document_native.dart' if (dart.library.js_interop) 'open_document_web.dart' as platform;

/// The two documents users accept (published separately, URLs from `GET /config`).
enum LegalDocument {
  privacy,
  terms;

  String label(AppLocalizations l10n) => switch (this) {
    privacy => l10n.privacyPolicy,
    terms => l10n.termsOfService,
  };

  String url(AppConfig config) => switch (this) {
    privacy => config.privacyUrl,
    terms => config.termsUrl,
  };
}

/// Opens a document: a new browser tab on the web, an in-app web view on iOS / Android. Overridden in tests.
final openLegalDocumentProvider = Provider<void Function(BuildContext context, String url, String title)>((ref) => platform.openDocument);

/// The documents that have a URL, each as a quiet link button, side by side.
class LegalLinks extends ConsumerWidget {
  const LegalLinks({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(appConfigProvider);
    final open = ref.watch(openLegalDocumentProvider);
    final docs = [
      for (final d in LegalDocument.values)
        if (d.url(config).isNotEmpty) d,
    ];
    if (docs.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        for (final d in docs)
          UButton.quiet(
            key: ValueKey('legal-${d.name}'),
            compact: true,
            onPressed: () => open(context, d.url(config), d.label(l10n)),
            label: Text(d.label(l10n)),
          ),
      ],
    );
  }
}
