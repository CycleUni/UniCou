// Regenerates every platform icon from UniCouMark (single source of the geometry).
//
// Rerun from the repo root (do not run this under plain `flutter test`; it lives outside test/ on purpose):
//   tool/brand_icons/generate_brand_icons.sh
// which runs `flutter test tool/brand_icons/generate_brand_icons_test.dart` (dart:ui renders each PNG on a
// transparent canvas) and then strips the alpha channel of the iOS icons with Pillow (iOS rejects alpha).
//
// Outputs: web/favicon.png, web/apple-touch-icon.png, web/icons/*, android mipmap-* (legacy launcher plus the
// adaptive foreground), ios AppIcon.appiconset, splash logos (ios LaunchImage.imageset, android drawable-*dpi/launch_logo.png;
// transparent, 120 logical units, same art proportion as the icons).
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/brand/unicou_mark.dart';

const _blue = Color(0xFF264A7A);
const _paper = Color(0xFFF7F5F0);

/// Draws on a [px] square. [tile]: blue ground (rounded by [radius] of the 120 box, 0 = full bleed);
/// [markBox]: side of the 120-unit design box in px, centred (the art itself spans ~64x68 of 120).
Future<void> _png(String path, int px, {bool tile = true, double radius = 0, double markBox = 1.0}) async {
  final rec = PictureRecorder();
  final canvas = Canvas(rec);
  final s = px.toDouble();
  if (tile) {
    final r = radius * s / 120;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(r)), Paint()..color = _blue);
  }
  final box = s * markBox;
  canvas.translate((s - box) / 2, (s - box) / 2);
  canvas.scale(box / s);
  const UniCouMarkPainter(bodyColor: _paper, spineColor: BrandColors.brickLight).paint(canvas, Size(s, s));
  final img = await rec.endRecording().toImage(px, px);
  final data = (await img.toByteData(format: ImageByteFormat.png))!;
  final f = File(path)..createSync(recursive: true);
  f.writeAsBytesSync(data.buffer.asUint8List());
}

void main() {
  test('generate brand icons', () async {
    await TestWidgetsFlutterBinding.ensureInitialized().runAsync(() async {
      // Web.
      await _png('web/favicon.png', 32, radius: 26);
      await _png('web/apple-touch-icon.png', 180); // iOS rounds it itself
      await _png('web/icons/Icon-192.png', 192, radius: 26);
      await _png('web/icons/Icon-512.png', 512, radius: 26);
      // Maskable: full bleed, art (radius ~47 of 60) sits inside the central 80% safe circle.
      await _png('web/icons/Icon-maskable-192.png', 192);
      await _png('web/icons/Icon-maskable-512.png', 512);

      // Android legacy launcher (rounded square) and adaptive foreground (108dp canvas, transparent).
      const legacy = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
      const adaptive = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432};
      for (final e in legacy.entries) {
        await _png('android/app/src/main/res/mipmap-${e.key}/ic_launcher.png', e.value, radius: 26);
      }
      for (final e in adaptive.entries) {
        // Design box 76dp of 108: art diameter ~60dp, inside the 66dp safe zone.
        await _png('android/app/src/main/res/mipmap-${e.key}/ic_launcher_foreground.png', e.value, tile: false, markBox: 76 / 108);
      }

      // Splash logo (transparent, 120pt/dp box, art fills the design box like the icons).
      const launchIos = {'': 120, '@2x': 240, '@3x': 360};
      for (final e in launchIos.entries) {
        await _png('ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage${e.key}.png', e.value, tile: false);
      }
      const launchAndroid = {'mdpi': 120, 'hdpi': 180, 'xhdpi': 240, 'xxhdpi': 360, 'xxxhdpi': 480};
      for (final e in launchAndroid.entries) {
        await _png('android/app/src/main/res/drawable-${e.key}/launch_logo.png', e.value, tile: false);
      }

      // iOS: full-bleed blue, no rounding (alpha is stripped by generate_brand_icons.sh).
      const ios = {
        '20x20@1x': 20,
        '20x20@2x': 40,
        '20x20@3x': 60,
        '29x29@1x': 29,
        '29x29@2x': 58,
        '29x29@3x': 87,
        '40x40@1x': 40,
        '40x40@2x': 80,
        '40x40@3x': 120,
        '60x60@2x': 120,
        '60x60@3x': 180,
        '76x76@1x': 76,
        '76x76@2x': 152,
        '83.5x83.5@2x': 167,
        '1024x1024@1x': 1024,
      };
      for (final e in ios.entries) {
        await _png('ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-${e.key}.png', e.value);
      }
    });
  });
}
