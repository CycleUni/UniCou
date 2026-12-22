import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/theme/typography.dart';
import 'package:unicou_app/core/theme/web_fonts.dart';

class _RecordingBundle extends CachingAssetBundle {
  _RecordingBundle({this.fail = false});

  final bool fail;
  final keys = <String>[];

  @override
  Future<ByteData> load(String key) {
    keys.add(key);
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

  test('the web loads both NotoSansTC weights under the fallback family', () async {
    final bundle = _RecordingBundle();
    await loadWebCjkFont(bundle: bundle);
    expect(bundle.keys, webCjkFontAssets);
    expect(AppTypography.cjkFallback, [webCjkFontFamily, webCjkFullFamily], reason: 'the full Regular backs up the Bold subset');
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
