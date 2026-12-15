import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The family `AppTypography.cjkFallback` names.
const webCjkFontFamily = 'NotoSansTC';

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
  await loader.load();
}

Future<ByteData?> _download(AssetBundle bundle, String asset) async {
  try {
    return await bundle.load(asset);
  } on Object catch (e) {
    debugPrint('$asset not loaded: $e');
    return null;
  }
}
