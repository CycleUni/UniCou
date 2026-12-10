/// The typesetter itself, imported `deferred` by `math_text.dart` so the Web only downloads it when needed.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';

import 'mhchem.dart';

Widget typeset({required String tex, required String source, required bool display, required TextStyle style}) {
  final size = style.fontSize ?? 14;
  // Roughly the letters it will draw: commands and braces take no room of their own.
  final glyphs = tex.replaceAll(RegExp(r'\\[A-Za-z]+|[{}^_ ]'), '').length + 1;
  final tall = display || tex.contains('frac');
  return _GuessedIntrinsics(
    guess: Size(size * 0.6 * glyphs, size * (tall ? 2.6 : 1.5)),
    child: FittedBox(
      // A formula wider than the line shrinks instead of being cut off.
      fit: BoxFit.scaleDown,
      child: Math.tex(
        expandChemistry(tex),
        mathStyle: display ? MathStyle.display : MathStyle.text,
        textStyle: style,
        // The paragraph already scales its inline widgets.
        textScaleFactor: 1,
        onErrorFallback: (_) => Text(source, style: style, textScaler: TextScaler.noScaling),
      ),
    ),
  );
}

/// The typesetter builds roots, arrows and brackets with `LayoutBuilder`, which throws when a parent asks for an
/// intrinsic size (dialogs, `IntrinsicWidth`). This answers those questions with [guess]; real layout is untouched.
class _GuessedIntrinsics extends SingleChildRenderObjectWidget {
  const _GuessedIntrinsics({required this.guess, required Widget super.child});

  final Size guess;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGuessedIntrinsics(guess);

  @override
  void updateRenderObject(BuildContext context, _RenderGuessedIntrinsics renderObject) => renderObject.guess = guess;
}

class _RenderGuessedIntrinsics extends RenderProxyBox {
  _RenderGuessedIntrinsics(this._guess);

  Size _guess;
  set guess(Size v) {
    if (v == _guess) return;
    _guess = v;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _guess.width;
  @override
  double computeMaxIntrinsicWidth(double height) => _guess.width;
  @override
  double computeMinIntrinsicHeight(double width) => _height(width);
  @override
  double computeMaxIntrinsicHeight(double width) => _height(width);

  /// Shrunk with the width, as the FittedBox does.
  double _height(double width) => _guess.height * math.min(1, width / _guess.width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(Size(math.min(_guess.width, constraints.maxWidth), _height(constraints.maxWidth)));

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => null;
}
