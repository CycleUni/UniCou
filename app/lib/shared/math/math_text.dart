import 'package:material_ui/material_ui.dart';

import 'math_render.dart' deferred as renderer;
import 'math_syntax.dart';

export 'math_syntax.dart' show mayHaveMath;

/// A question or option text with its formulas typeset (SDD §22.53.1). Without a formula it is exactly a [Text].
/// Formulas are drawn by the app with bundled fonts: no HTML, no network. One that does not parse is shown as typed.
/// [textKey] goes on the [Text] itself.
class MathText extends StatelessWidget {
  const MathText(this.data, {super.key, this.textKey, this.style, this.maxLines, this.overflow, this.textAlign});

  final String data;
  final Key? textKey;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final parts = splitMath(data);
    if (!parts.any((p) => p.isFormula)) {
      return Text(data, key: textKey, style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
    }
    final effective = DefaultTextStyle.of(context).style.merge(style);
    final spans = <InlineSpan>[];
    for (var i = 0; i < parts.length; i++) {
      final p = parts[i];
      if (!p.isFormula) {
        var text = p.source;
        // A display formula is already on its own line: the typed line breaks around it would add blank ones.
        if (i > 0 && parts[i - 1].display && text.startsWith('\n')) text = text.substring(1);
        if (i + 1 < parts.length && parts[i + 1].display && text.endsWith('\n')) text = text.substring(0, text.length - 1);
        if (text.isNotEmpty) spans.add(TextSpan(text: text));
        continue;
      }
      if (p.display && i > 0) spans.add(const TextSpan(text: '\n'));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: _Formula(part: p, style: effective),
        ),
      );
      if (p.display && i + 1 < parts.length) spans.add(const TextSpan(text: '\n'));
    }
    return Text.rich(
      TextSpan(children: spans),
      key: textKey,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      // Screen readers get what was typed.
      semanticsLabel: data,
    );
  }
}

/// The typesetter is its own download on the Web (~0.8 MB of code), fetched when the first formula appears; the
/// native App has it at once.
bool _loaded = false;
Future<void>? _loading;

Future<void> loadMathRenderer() => _loading ??= renderer.loadLibrary().then(
  (_) {
    _loaded = true;
  },
  onError: (Object e) {
    // Tried again the next time a formula is built.
    _loading = null;
    throw e;
  },
);

/// One formula; what was typed until the typesetter is there.
class _Formula extends StatefulWidget {
  const _Formula({required this.part, required this.style});

  final MathPart part;
  final TextStyle style;

  @override
  State<_Formula> createState() => _FormulaState();
}

class _FormulaState extends State<_Formula> {
  @override
  void initState() {
    super.initState();
    if (!_loaded) {
      loadMathRenderer().then((_) {
        if (mounted) setState(() {});
      }, onError: (Object _) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.part;
    if (!_loaded) return Text(p.source, style: widget.style, textScaler: TextScaler.noScaling);
    return renderer.typeset(tex: p.tex!, source: p.source, display: p.display, style: widget.style);
  }
}
