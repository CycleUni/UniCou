import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The family `AppTypography.cjkFallback` names first: the characters that load before the first frame.
const webCjkFontFamily = 'NotoSansTC';

/// The family `AppTypography.cjkFallback` names second: the full Regular, loaded after the first frame. Its own name,
/// because the engine does not look in a family's other weight for a character the Bold subset lacks (饋): it would ask
/// fonts.gstatic.com, which the page's policy stops, and draw nothing.
const webCjkFullFontFamily = 'NotoSansTC Full';

/// Loaded before the first frame (and preloaded by web/index.html): Regular and Bold cut to the same ~6k common
/// characters plus every character in lib/ (tool/subset_cjk_font.py), ~2.7 MB instead of ~6.9 MB.
const webCjkFontAssets = ['assets/fonts/NotoSansTC-Regular-Common.otf', 'assets/fonts/NotoSansTC-Bold.otf'];

/// The full Regular (~21k characters, ~5.5 MB): names and other text outside the common set. Until it arrives,
/// such a character shows as a missing glyph; the text is laid out again once it has loaded.
const webCjkFullFontAsset = 'assets/fonts/NotoSansTC-Regular.otf';

/// Written by tool/build_web.sh: the pubspec fonts (serif headings, KaTeX) taken out of FontManifest.json so the
/// engine does not wait for them (~2.1 MB) before main() runs. Same shape as FontManifest.json.
const webDeferredFontManifest = 'DeferredFontManifest.json';

/// SDD §7.1: the web build never fetches fonts from gstatic, so it ships its own CJK font. iOS and Android have
/// one in the system (PingFang TC / Noto Sans CJK, picked by the app's locale), so pubspec.yaml declares these
/// files as web-only assets instead of `fonts:` (which every platform bundles, ~7 MB). Awaited before runApp,
/// as the engine awaits `fonts:` entries, so the first frame already has the common glyphs. Like the engine, a
/// failed download is logged and the app starts anyway (Chinese text then shows missing glyphs).
Future<void> loadWebCjkFont({AssetBundle? bundle}) => _loadFamily(bundle ?? rootBundle, webCjkFontFamily, webCjkFontAssets);

/// After the first frame: the full CJK Regular and the fonts tool/build_web.sh deferred, all in parallel. Headings
/// show in the sans font and formulas in the fallback until theirs arrive; registering a font lays text out again.
Future<void> loadDeferredWebFonts({AssetBundle? bundle}) async {
  final b = bundle ?? rootBundle;
  await Future.wait([
    _loadFamily(b, webCjkFullFontFamily, [webCjkFullFontAsset]),
    for (final (family, assets) in await _deferredFamilies(b)) _loadFamily(b, family, assets),
  ]);
}

/// The families in [webDeferredFontManifest], or none when the build has no such file (debug builds, tests).
Future<List<(String, List<String>)>> _deferredFamilies(AssetBundle bundle) async {
  try {
    final manifest = jsonDecode(await bundle.loadString(webDeferredFontManifest, cache: false)) as List<dynamic>;
    return [
      for (final family in manifest.cast<Map<String, dynamic>>())
        (
          family['family'] as String,
          [for (final font in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) font['asset'] as String],
        ),
    ];
  } on Object {
    return const [];
  }
}

Future<void> _loadFamily(AssetBundle bundle, String family, List<String> assets) async {
  // The files download in parallel; one that failed is left out rather than failing the others.
  final files = await Future.wait([for (final asset in assets) _download(bundle, asset)]);
  if (files.nonNulls.isEmpty) return;
  final loader = FontLoader(family);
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
