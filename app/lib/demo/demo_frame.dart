import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n/locale.dart';
import '../core/l10n/locale_sync.dart';
import '../core/theme/web_fonts.dart';

/// `?banner=` values that hide the strip.
const _hideValues = {'0', 'off', 'false', 'no', 'hide'};

/// Whether the page's query shows the strip: yes, unless `?banner=0` (or off, false, no, hide).
bool showDemoBanner(Map<String, String> query) => !_hideValues.contains(query['banner']?.toLowerCase());

/// The strip's words, per App language (core/l10n/locale.dart supportedLocales).
const demoBannerLabels = {'zh': '示範模式', 'en': 'Demo mode'};

/// A strip above the App saying this is the demo, so nobody mistakes it for their own account. It follows the App's
/// language, also after a change in the App's settings.
class DemoFrame extends ConsumerWidget {
  const DemoFrame({super.key, this.banner = true, required this.child});

  /// Without the strip the frame stays: building the App during layout keeps the browser's first focus event, which
  /// comes before the first layout, from finding a page without a size (an error in the console).
  final bool banner;
  final Widget child;

  // A strip above the App rather than a badge over it, so it never covers a button.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(languageProvider).locale ?? resolveLocale(ref.watch(deviceLocalesProvider));
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (banner)
            ColoredBox(
              color: const Color(0xFF1F3A5F),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ).add(EdgeInsets.only(top: MediaQuery.paddingOf(context).top)),
                child: Text(
                  demoBannerLabels[locale.languageCode] ?? demoBannerLabels['zh']!,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 12,
                    fontFamily: webCjkFontFamily,
                    decoration: TextDecoration.none,
                  ),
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
                  child: child,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
