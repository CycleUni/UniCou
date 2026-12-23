// Takes the fonts the first frame does not need out of the Web build's FontManifest.json, which the engine
// downloads in full before main() runs, and writes them to DeferredFontManifest.json, which the app loads after
// its first frame (lib/core/theme/web_fonts.dart). Headings then show in the sans font, and formulas in the
// fallback, for the moment until theirs arrive.
//
//   dart run tool/split_font_manifest.dart build/web/assets
import 'dart:convert';
import 'dart:io';

/// The file the app reads (`webDeferredFontManifest` in lib/core/theme/web_fonts.dart; a plain Dart tool cannot import
/// that Flutter file, so test/core/theme/web_fonts_test.dart checks the two names match).
const deferredFontManifest = 'DeferredFontManifest.json';

/// The families moved out: the serif headings (~1.4 MB) and KaTeX for formulas (~0.7 MB).
bool deferred(String family) => family == 'NotoSerifTC' || family.startsWith('packages/flutter_math_fork/');

/// [manifest] split into the families kept for the engine and the deferred ones.
(List<Object?>, List<Object?>) splitFontManifest(List<Object?> manifest) {
  bool isDeferred(Object? f) => deferred((f! as Map<String, Object?>)['family']! as String);
  return (
    [
      for (final f in manifest)
        if (!isDeferred(f)) f,
    ],
    [
      for (final f in manifest)
        if (isDeferred(f)) f,
    ],
  );
}

void main(List<String> args) {
  final dir = args.single;
  final file = File('$dir/FontManifest.json');
  final (kept, moved) = splitFontManifest(jsonDecode(file.readAsStringSync()) as List<Object?>);
  file.writeAsStringSync(jsonEncode(kept));
  File('$dir/$deferredFontManifest').writeAsStringSync(jsonEncode(moved));
  stdout.writeln('deferred ${moved.length} font families to $deferredFontManifest');
}
