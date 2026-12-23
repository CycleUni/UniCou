import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/theme/typography.dart';
import 'package:unicou_app/core/theme/web_fonts.dart';

import '../../../tool/split_font_manifest.dart';

class _RecordingBundle extends CachingAssetBundle {
  _RecordingBundle({this.fail = false});

  final bool fail;
  final keys = <String>[];

  /// Served for the deferred manifest; null: the build has none.
  String? deferredManifest;

  @override
  Future<ByteData> load(String key) {
    keys.add(key);
    if (key == webDeferredFontManifest) {
      final m = deferredManifest;
      return m == null ? Future.error(FlutterError('no $key')) : Future.value(ByteData.sublistView(utf8.encode(m)));
    }
    return fail ? Future.error(FlutterError('offline')) : rootBundle.load(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('NotoSansTC is an asset, not a pubspec font, so the engine does not register it on every platform', () async {
    final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
    final families = [for (final f in fonts) (f as Map<String, dynamic>)['family']];
    expect(families, isNot(contains('NotoSansTC')));
    expect(families, contains(AppTypography.serif), reason: 'brand headings stay on every platform');
    // The test bundle carries every platform's assets; `platforms: [web]` in pubspec.yaml keeps these out of
    // the Android and iOS builds.
    final assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    expect(assets, containsAll(webCjkFontAssets));
  });

  test('before the first frame the web loads only the common characters, in both weights', () async {
    final bundle = _RecordingBundle();
    await loadWebCjkFont(bundle: bundle);
    expect(bundle.keys, webCjkFontAssets);
    expect(webCjkFontAssets, isNot(contains(webCjkFullFontAsset)));
    expect(AppTypography.cjkFallback, [webCjkFontFamily, webCjkFullFontFamily], reason: 'common first, then the full font');
  });

  test('after the first frame the web loads the full Regular and the deferred families', () async {
    final bundle = _RecordingBundle()
      ..deferredManifest = jsonEncode([
        {
          'family': AppTypography.serif,
          'fonts': [
            {'asset': 'assets/fonts/NotoSerifTC-Bold.otf', 'weight': 700},
          ],
        },
      ]);
    await loadDeferredWebFonts(bundle: bundle);
    expect(bundle.keys, containsAll([webCjkFullFontAsset, webDeferredFontManifest, 'assets/fonts/NotoSerifTC-Bold.otf']));
  });

  test('a build without the deferred manifest still loads the full Regular', () async {
    final bundle = _RecordingBundle();
    await loadDeferredWebFonts(bundle: bundle);
    expect(bundle.keys, [webCjkFullFontAsset, webDeferredFontManifest]);
  });

  test('the build defers the serif headings and KaTeX, and keeps the icon fonts for the first frame', () {
    final (kept, moved) = splitFontManifest([
      {'family': 'MaterialIcons'},
      {'family': AppTypography.serif},
      {'family': 'packages/lucide_icons_flutter/Lucide'},
      {'family': 'packages/flutter_math_fork/KaTeX_Main'},
    ]);
    String name(Object? f) => (f! as Map<String, Object?>)['family']! as String;
    expect(kept.map(name), ['MaterialIcons', 'packages/lucide_icons_flutter/Lucide']);
    expect(moved.map(name), [AppTypography.serif, 'packages/flutter_math_fork/KaTeX_Main']);
    expect(deferredFontManifest, webDeferredFontManifest, reason: 'the tool writes the file the app reads');
  });

  test('the common Regular holds every character in the app strings', () {
    // tool/subset_cjk_font.py must run again when new strings bring a character the file lacks.
    final arb = Directory('lib/l10n').listSync().whereType<File>().where((f) => f.path.endsWith('.arb'));
    final chars = {
      for (final f in arb)
        for (final v in (jsonDecode(f.readAsStringSync()) as Map<String, dynamic>).values.whereType<String>()) ...v.runes,
    }.where((c) => c >= 0x3400 && c <= 0x9FFF);
    final cmap = _cmap(File('assets/fonts/NotoSansTC-Regular-Common.otf').readAsBytesSync());
    expect(cmap.length, greaterThan(6000), reason: 'the reader found the common set');
    expect(chars.where((c) => !cmap.contains(c)).map(String.fromCharCode), isEmpty);
  });

  test('web/index.html preloads exactly the files the app loads', () {
    final preloads = RegExp(r'<link rel="preload" href="([^"]+)" as="fetch" crossorigin>')
        .allMatches(File('web/index.html').readAsStringSync())
        .map((m) => m[1]);
    // Flutter serves asset `x` at `assets/x`.
    expect(preloads, [for (final a in webCjkFontAssets) 'assets/$a']);
  });

  test('a failed download still lets the app start', () async {
    await expectLater(loadWebCjkFont(bundle: _RecordingBundle(fail: true)), completes);
  });
}

/// The code points an OpenType font maps (cmap formats 4 and 12, which Noto uses).
Set<int> _cmap(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  final tables = d.getUint16(4);
  var cmap = -1;
  for (var i = 0; i < tables; i++) {
    final rec = 12 + 16 * i;
    if (String.fromCharCodes(bytes.sublist(rec, rec + 4)) == 'cmap') cmap = d.getUint32(rec + 8);
  }
  final out = <int>{};
  for (var i = 0; i < d.getUint16(cmap + 2); i++) {
    final sub = cmap + d.getUint32(cmap + 4 + 8 * i + 4);
    switch (d.getUint16(sub)) {
      case 4:
        final segs = d.getUint16(sub + 6) ~/ 2;
        final ends = sub + 14, starts = ends + 2 * segs + 2, deltas = starts + 2 * segs, offsets = deltas + 2 * segs;
        for (var s = 0; s < segs; s++) {
          final end = d.getUint16(ends + 2 * s), start = d.getUint16(starts + 2 * s);
          final delta = d.getInt16(deltas + 2 * s), ro = d.getUint16(offsets + 2 * s);
          for (var c = start; c <= end && c != 0xFFFF; c++) {
            final glyph = ro == 0 ? (c + delta) & 0xFFFF : d.getUint16(offsets + 2 * s + ro + 2 * (c - start));
            if (glyph != 0) out.add(c);
          }
        }
      case 12:
        for (var g = 0; g < d.getUint32(sub + 12); g++) {
          final grp = sub + 16 + 12 * g;
          for (var c = d.getUint32(grp); c <= d.getUint32(grp + 4); c++) {
            out.add(c);
          }
        }
    }
  }
  return out;
}
