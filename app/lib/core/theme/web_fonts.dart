import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The family `AppTypography.cjkFallback` names.
const webCjkFontFamily = 'NotoSansTC';

/// The Regular file once more under its own name. The engine does not look in a family's other weight for a character
/// the Bold subset lacks (饋): it would ask fonts.gstatic.com, which the page's policy stops, and draw nothing.
const webCjkFullFontFamily = 'NotoSansTC Full';

/// Regular (full TC subset) and Bold (~5.4k common characters), SIL OFL, in assets/fonts.
const webCjkFontAssets = ['assets/fonts/NotoSansTC-Regular.otf', 'assets/fonts/NotoSansTC-Bold.otf'];

/// SDD §7.1: the web build never fetches fonts from gstatic, so it ships its own CJK font. iOS and Android have
/// one in the system (PingFang TC / Noto Sans CJK, picked by the app's locale), so pubspec.yaml declares these
/// files as web-only assets instead of `fonts:` (which every platform bundles, ~7 MB). Awaited before runApp,
/// as the engine awaits `fonts:` entries, so the first frame already has the glyphs. Like the engine, a failed
/// download is logged and the app starts anyway (Chinese text then shows missing glyphs).
Future<void> loadWebCjkFont({AssetBundle? bundle}) async {
  final b = bundle ?? rootBundle;
  // Both files download in parallel; a weight that failed is left out rather than failing the other.
  final files = await Future.wait([for (final asset in webCjkFontAssets) _download(b, asset)]);
  final loader = FontLoader(webCjkFontFamily);
  for (final data in files.nonNulls) {
    loader.addFont(Future.value(data));
  }
  final full = FontLoader(webCjkFullFontFamily);
  if (files.first case final regular?) full.addFont(Future.value(regular));
  await Future.wait([loader.load(), full.load()]);
}

Future<ByteData?> _download(AssetBundle bundle, String asset) async {
  try {
    return await bundle.load(asset);
  } on Object catch (e) {
    debugPrint('$asset not loaded: $e');
    return null;
  }
}
