import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'spacing_scale_baseline.dart';

/// Holds the app to its own scales (lib/core/theme/tokens.dart): paddings and gaps are multiples of 4 (`AppSpacing`), corner
/// radii are `AppRadius` steps. What was off the scale when this test came is listed in spacing_scale_baseline.dart; nothing
/// may be added to it, and what gets fixed leaves it.

/// Generated code, and the logo, which is a drawing.
const _skipped = ['lib/l10n/gen/', 'lib/shared/brand/unicou_mark.dart'];

final _insets = RegExp(r'\bEdgeInsets(?:Directional)?\.\w+\(');
final _gap = RegExp(r'\bSizedBox\(\s*(?:width|height):\s*(\d+(?:\.\d+)?),?\s*\)');
final _radius = RegExp(r'\bRadius\.circular\(\s*(\d+(?:\.\d+)?)|\bBorderRadius\.circular\(\s*(\d+(?:\.\d+)?)');

/// A number that is a length: not part of a name, not a factor (`* 0.5`, `/ 2`) and not a limit (`> 600`).
final _length = RegExp(r'(?<![\w.])(?<![*/<>=]\s*)\d+(?:\.\d+)?(?![\w.])(?!\s*[*<>])');

/// The arguments of the call whose opening bracket ends at [start].
String _arguments(String code, int start) {
  var depth = 1;
  var end = start;
  while (end < code.length && depth > 0) {
    if (code[end] == '(') depth++;
    if (code[end] == ')') depth--;
    end++;
  }
  return code.substring(start, end - 1);
}

String _withoutComments(String source) => source.replaceAll(RegExp(r'(?<!:)//.*'), '');

List<num> offScaleSpacing(String source) {
  final code = _withoutComments(source);
  final values = [
    for (final m in _insets.allMatches(code))
      for (final n in _length.allMatches(_arguments(code, m.end))) num.parse(n[0]!),
    for (final m in _gap.allMatches(code)) num.parse(m[1]!),
  ];
  return values.where((v) => v % 4 != 0).toList()..sort();
}

List<num> literalRadii(String source) => [for (final m in _radius.allMatches(_withoutComments(source))) num.parse(m[1] ?? m[2]!)]..sort();

/// What [found] has that [known] does not, counting repeats.
List<num> _extra(List<num> found, List<num> known) {
  final left = [...known];
  return [
    for (final v in found)
      if (!left.remove(v)) v,
  ];
}

void _compare(List<num> Function(String source) scan, Map<String, List<num>> baseline, String rule) {
  final found = <String, List<num>>{};
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    final path = f.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart') || _skipped.any(path.startsWith)) continue;
    final values = scan(f.readAsStringSync());
    if (values.isNotEmpty) found[path] = values;
  }
  final added = <String>[];
  final gone = <String>[];
  for (final path in {...found.keys, ...baseline.keys}.toList()..sort()) {
    final now = found[path] ?? const [];
    final known = baseline[path] ?? const [];
    final more = _extra(now, known);
    final fewer = _extra(known, now);
    if (more.isNotEmpty) added.add('$path: ${more.join(', ')}');
    if (fewer.isNotEmpty) gone.add('$path: ${fewer.join(', ')}');
  }
  expect(added, isEmpty, reason: '$rule New here:\n${added.join('\n')}');
  expect(gone, isEmpty, reason: 'Fixed: take these out of spacing_scale_baseline.dart:\n${gone.join('\n')}');
}

void main() {
  test('the scan finds what is off the scale and leaves the rest', () {
    expect(offScaleSpacing('EdgeInsets.fromLTRB(16, 6, 16, wide ? 10 : 12)'), [6, 10]);
    expect(offScaleSpacing('EdgeInsets.only(\n  bottom: MediaQuery.paddingOf(context).bottom + 14,\n)'), [14]);
    expect(offScaleSpacing('EdgeInsets.all(size.width * 0.05), EdgeInsets.all(w > 601 ? 24 : gap / 2)'), isEmpty);
    expect(offScaleSpacing('const SizedBox(height: 10), SizedBox(width: 8), SizedBox(height: 50, child: x)'), [10]);
    expect(offScaleSpacing('// EdgeInsets.all(7)'), isEmpty);
    expect(literalRadii('BorderRadius.circular(8), Radius.circular(3), BorderRadius.circular(AppRadius.card)'), [3, 8]);
  });

  test('paddings and gaps are on the 4-point scale', () {
    _compare(offScaleSpacing, knownOffScaleSpacing, 'Use a multiple of 4 (AppSpacing).');
  });

  test('corner radii come from AppRadius', () {
    _compare(literalRadii, knownLiteralRadii, 'Use an AppRadius step.');
  });
}
