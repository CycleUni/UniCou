import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/config/env.dart';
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

/// The line under the sign-in buttons (UniBooks' login page): "signing in means you agree to the Terms of Service and
/// the Privacy Policy", each name a link. Signing in is the acceptance (the session records it); documents without a
/// URL are left out, and with neither there is no line.
class LegalNotice extends ConsumerWidget {
  const LegalNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(appConfigProvider);
    final open = ref.watch(openLegalDocumentProvider);
    final docs = [
      for (final d in [LegalDocument.terms, LegalDocument.privacy])
        if (d.url(config).isNotEmpty) d,
    ];
    if (docs.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final linkStyle = style?.copyWith(color: theme.colorScheme.primary, decoration: TextDecoration.underline);
    InlineSpan link(LegalDocument d) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: Semantics(
        link: true,
        child: GestureDetector(
          key: ValueKey('legal-${d.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => open(context, d.url(config), d.label(l10n)),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Text(d.label(l10n), style: linkStyle),
          ),
        ),
      ),
    );
    return Text.rich(
      key: const ValueKey('legal-notice'),
      TextSpan(
        style: style,
        children: [
          TextSpan(text: l10n.legalNoticePrefix),
          for (final (i, d) in docs.indexed) ...[if (i > 0) TextSpan(text: l10n.legalNoticeAnd), link(d)],
          TextSpan(text: l10n.legalNoticeSuffix),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

/// The help centre's About page ([Env.aboutBase]), in the UI language: English pages live under `/en`. In the
/// native web view it asks for the site's embed mode (no site navigation: the page's title bar and back button
/// do that) in the app's current appearance; on the web it opens as its own site in a new tab.
String aboutUrl(BuildContext context) {
  final page = '${Env.aboutBase}${Localizations.localeOf(context).languageCode == 'en' ? '/en' : ''}/us';
  return kIsWeb ? page : '$page?embed&theme=${Theme.of(context).brightness.name}';
}

/// Opens the About page the same way as the documents above.
void openAbout(BuildContext context, WidgetRef ref) =>
    ref.read(openLegalDocumentProvider)(context, aboutUrl(context), AppLocalizations.of(context).aboutUniCou);

/// "About UniCou" under the sign-in form: always there, unlike the documents, which need a URL from `/config`.
class AboutLink extends ConsumerWidget {
  const AboutLink({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: UButton.quiet(
      key: const ValueKey('about-link'),
      compact: true,
      label: Text(AppLocalizations.of(context).aboutUniCou),
      onPressed: () => openAbout(context, ref),
    ),
  );
}
