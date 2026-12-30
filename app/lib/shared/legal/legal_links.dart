import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/config/env.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'open_document_native.dart' if (dart.library.js_interop) 'open_document_web.dart' as platform;

/// The two documents users accept: the URLs from `GET /config` when the server sets them, else the help centre's
/// pages of the same name (empty when the build has no help centre either). The server gives the help centre's own
/// pages by their public address, without the embed mode, theme and language that [helpCentreUrl] adds; those two
/// addresses open like the About page.
enum LegalDocument {
  privacy,
  terms;

  String label(AppLocalizations l10n) => switch (this) {
    privacy => l10n.privacyPolicy,
    terms => l10n.termsOfService,
  };

  String url(BuildContext context, AppConfig config) {
    final configured = switch (this) {
      privacy => config.privacyUrl,
      terms => config.termsUrl,
    };
    return configured.isEmpty || configured == '${Env.aboutBase}/$name' ? helpCentreUrl(context, name) : configured;
  }
}

/// Opens a document in an app page (an iframe on the web, a web view on iOS / Android) or, where it cannot be shown
/// there, in the browser; an empty [url] says the document cannot be opened. Overridden in tests.
final openLegalDocumentProvider = Provider<void Function(BuildContext context, String url, String title)>(
  (ref) => (context, url, title) {
    if (url.isEmpty) {
      showToast(context, AppLocalizations.of(context).legalUnavailable, key: const ValueKey('legal-unavailable'));
      return;
    }
    platform.openDocument(context, url, title);
  },
);

/// The line under the sign-in buttons (UniBooks' login page): "signing in means you agree to the Terms of Service and
/// the Privacy Policy", each name a link. Signing in is the acceptance (the session records it).
class LegalNotice extends ConsumerWidget {
  const LegalNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final config = ref.watch(appConfigProvider);
    final open = ref.watch(openLegalDocumentProvider);
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final linkStyle = style?.copyWith(color: theme.colorScheme.primary, decoration: TextDecoration.underline);
    InlineSpan link(LegalDocument d) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      // One node: a screen reader stops on something that is both a link and can be opened.
      child: MergeSemantics(
        child: Semantics(
          link: true,
          // Focusable and activated by Enter / Space as well as by pointer, unlike a bare GestureDetector.
          child: UTappable(
            key: ValueKey('legal-${d.name}'),
            button: false,
            onTap: () => open(context, d.url(context, config), d.label(l10n)),
            builder: (context, states) => Text(
              d.label(l10n),
              style: states.contains(WidgetState.focused) || states.contains(WidgetState.hovered)
                  ? linkStyle?.copyWith(decorationThickness: 2.5)
                  : linkStyle,
            ),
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
          link(LegalDocument.terms),
          TextSpan(text: l10n.legalNoticeAnd),
          link(LegalDocument.privacy),
          TextSpan(text: l10n.legalNoticeSuffix),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

/// A page of the help centre ([Env.aboutBase]), in the UI language: English pages live under `/en`, in the site's
/// embed mode (no site navigation: the app page's title bar and back button do that) and the app's current
/// appearance. It opens in an app page: a web view on iOS / Android, an iframe on the web.
String helpCentreUrl(BuildContext context, String page) => Env.aboutBase.isEmpty
    ? ''
    : '${Env.aboutBase}${Localizations.localeOf(context).languageCode == 'en' ? '/en' : ''}/$page'
          '?embed&theme=${Theme.of(context).brightness.name}';

/// The help centre's About page.
String aboutUrl(BuildContext context) => helpCentreUrl(context, 'us');

/// Opens the About page the same way as the documents above.
void openAbout(BuildContext context, WidgetRef ref) =>
    ref.read(openLegalDocumentProvider)(context, aboutUrl(context), AppLocalizations.of(context).aboutUniCou);
