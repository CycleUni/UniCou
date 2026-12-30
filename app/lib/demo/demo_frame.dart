import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n/locale.dart';
import '../core/l10n/locale_sync.dart';
import '../core/theme/web_fonts.dart';
import '../shared/ui/tappable.dart';

/// `?banner=` values that hide the strip.
const _hideValues = {'0', 'off', 'false', 'no', 'hide'};

/// Whether the page's query shows the strip: yes, unless `?banner=0` (or off, false, no, hide).
bool showDemoBanner(Map<String, String> query) => !_hideValues.contains(query['banner']?.toLowerCase());

/// The strip's words, per App language (core/l10n/locale.dart supportedLocales).
const demoBannerLabels = {'zh': '示範模式', 'en': 'Demo mode'};

/// The strip's way back to the welcome page.
const demoWelcomeLabels = {'zh': '切換身分或功能', 'en': 'Change role or feature'};

/// A strip above the App saying this is the demo, so nobody mistakes it for their own account. It follows the App's
/// language, also after a change in the App's settings.
class DemoFrame extends ConsumerWidget {
  const DemoFrame({super.key, this.banner = true, this.toWelcome, required this.child});

  /// Goes to the welcome page in the App's language; null where there is nothing to go back to.
  final void Function(WidgetRef ref, {required bool english})? toWelcome;

  /// Without the strip the frame stays: building the App during layout keeps the browser's first focus event, which
  /// comes before the first layout, from finding a page without a size (an error in the console).
  final bool banner;
  final Widget child;

  // A strip above the App rather than a badge over it, so it never covers a button.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(languageProvider).locale ?? resolveLocale(ref.watch(deviceLocalesProvider));
    const style = TextStyle(
      color: Color(0xFFFFFFFF),
      fontSize: 12,
      fontFamily: webCjkFontFamily,
      decoration: TextDecoration.none,
      decorationColor: Color(0xFFFFFFFF),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (banner)
            ColoredBox(
              color: const Color(0xFF1F3A5F),
              child: Padding(
                padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        demoBannerLabels[locale.languageCode] ?? demoBannerLabels['zh']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                    if (toWelcome case final toWelcome?)
                      UTappable(
                        key: const ValueKey('demo-to-welcome'),
                        // The ring's colour is the App's theme's, which is below this strip.
                        focusRing: false,
                        onTap: () => toWelcome(ref, english: locale.languageCode == 'en'),
                        builder: (_, _) => Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            demoWelcomeLabels[locale.languageCode] ?? demoWelcomeLabels['zh']!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.copyWith(decoration: TextDecoration.underline),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          // The App sizes itself from MediaQuery, so give it the space under the strip.
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                // From the page, so a change of light / dark or text size while open reaches the App.
                final mq = MediaQuery.of(context);
                return MediaQuery(
                  data: !banner
                      ? mq
                      : mq.copyWith(size: box.biggest, padding: mq.padding.copyWith(top: 0), viewPadding: mq.viewPadding.copyWith(top: 0)),
                  // A page of its own to screen readers: the App's routes hide what was drawn before them, the strip too.
                  child: Semantics(container: true, child: child),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
