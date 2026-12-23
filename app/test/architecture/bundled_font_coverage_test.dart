// Every Chinese character the app writes (lib/**/*.dart and the arb files) must be in the bundled fonts, or it
// is drawn in the Regular weight on the web (bold sans, web_fonts.dart webCjkFullFontFamily) or switches to another typeface mid-word (serif headings).
// Reads each font's cmap table directly, so no rendering and no font tooling is needed.
//
// The known gaps below are what the current subsets lack; regenerate the subsets (pyftsubset --text-file with
// every character of lib/) to empty them. The test fails on a new gap, and on a listed gap that is no longer one,
// so the lists always say exactly what is missing.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Characters the app uses that the bundled subsets lack today.
const _knownGaps = {
  'assets/fonts/NotoSerifTC-Bold.otf': '優嚴壓壞懂應懷據擷擺擾曆橫檻歡牆環礎穫篩簡繫繼續聲職聽舉螢觀講謹警議護讚豁趨轉辨避邊醒鍵鎖鑰閾險難霸額顛饋騷驟澳韓擴鏡雜鹽',
  'assets/fonts/NotoSansTC-Bold.otf': '閾饋',
  'assets/fonts/NotoSansTC-Regular.otf': '',
};

/// Not text: the ends of character ranges and simplified forms inside RegExp patterns, never displayed.
final _notText = '㐀鿿＀｠无没'.runes.toSet();

/// Han ideographs, CJK punctuation and full-width forms: the ranges the subsets are meant to cover. Other symbols
/// (arrows, check marks, emoji) come from the platform's own fallback fonts.
bool _isCjk(int r) =>
    (r >= 0x3000 && r <= 0x303F) || (r >= 0x3400 && r <= 0x4DBF) || (r >= 0x4E00 && r <= 0x9FFF) || (r >= 0xFF00 && r <= 0xFFEF);

Set<int> appCharacters() {
  final out = <int>{};
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => (f.path.endsWith('.dart') || f.path.endsWith('.arb')) && !f.path.contains('/l10n/gen/'))
      // The demo's made-up course stands in for what people type (names, answers), which the subsets never cover.
      .where((f) => !f.path.contains('lib/demo/'));
  for (final f in files) {
    out.addAll(f.readAsStringSync().runes.where((r) => _isCjk(r) && !_notText.contains(r)));
  }
  return out;
}

/// Code points mapped by an OpenType font's cmap (formats 4 and 12, which is what Noto CJK ships).
Set<int> cmapCodePoints(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  final numTables = d.getUint16(4);
  int? cmap;
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    if (String.fromCharCodes(bytes.sublist(rec, rec + 4)) == 'cmap') cmap = d.getUint32(rec + 8);
  }
  if (cmap == null) throw StateError('no cmap table');
  final out = <int>{};
  final subtables = d.getUint16(cmap + 2);
  for (var i = 0; i < subtables; i++) {
    final at = cmap + d.getUint32(cmap + 4 + i * 8 + 4);
    switch (d.getUint16(at)) {
      case 4:
        final segX2 = d.getUint16(at + 6);
        final ends = at + 14, starts = ends + segX2 + 2, deltas = starts + segX2, offsets = deltas + segX2;
        for (var s = 0; s < segX2; s += 2) {
          final end = d.getUint16(ends + s), start = d.getUint16(starts + s);
          final delta = d.getInt16(deltas + s), rangeOffset = d.getUint16(offsets + s);
          for (var c = start; c <= end && c != 0xFFFF; c++) {
            final glyph = rangeOffset == 0 ? (c + delta) & 0xFFFF : d.getUint16(offsets + s + rangeOffset + (c - start) * 2);
            if (glyph != 0) out.add(c);
          }
        }
      case 12:
        final groups = d.getUint32(at + 12);
        for (var g = 0; g < groups; g++) {
          final rec = at + 16 + g * 12;
          final start = d.getUint32(rec), end = d.getUint32(rec + 4);
          for (var c = start; c <= end; c++) {
            out.add(c);
          }
        }
    }
  }
  return out;
}

String _chars(Iterable<int> runes) => String.fromCharCodes(runes.toList()..sort());

void main() {
  final used = appCharacters();

  test('the app writes Chinese (the scan finds the strings)', () {
    expect(used.length, greaterThan(500));
  });

  for (final MapEntry(key: path, value: known) in _knownGaps.entries) {
    test('$path has every character the app writes, apart from the known gaps', () {
      final mapped = cmapCodePoints(File(path).readAsBytesSync());
      final missing = used.difference(mapped);
      final listed = known.runes.toSet();
      final fresh = missing.difference(listed);
      final fixed = listed.difference(missing);
      expect(fresh, isEmpty, reason: '$path lacks ${_chars(fresh)}: regenerate the subset with these characters');
      expect(fixed, isEmpty, reason: '$path now has ${_chars(fixed)}: remove them from _knownGaps');
    });
  }
}
