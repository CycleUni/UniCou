import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/live/auto_fit_text.dart';
import 'package:unicou_app/features/live/vote_bars.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/math/math_preview.dart';
import 'package:unicou_app/shared/math/math_syntax.dart';
import 'package:unicou_app/shared/math/math_text.dart';
import 'package:unicou_app/shared/math/mhchem.dart';

List<String> formulas(String s) => [
  for (final p in splitMath(s))
    if (p.isFormula) p.tex!,
];

Widget host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 320, child: child)),
  ),
);

void main() {
  setUpAll(loadMathRenderer);

  group('splitMath', () {
    test('finds inline, display and bare chemistry', () {
      expect(formulas(r'若 \(x^2\) 與 \[\frac{1}{2}\] 且 $$\sqrt{2}$$，\ce{H2O}'), [r'x^2', r'\frac{1}{2}', r'\sqrt{2}', r'\ce{H2O}']);
      expect(splitMath(r'a \[b\] c').where((p) => p.display).length, 1);
    });

    test('leaves money and unfinished delimiters alone', () {
      for (final s in [r'$100 元漲到 $200 元', r'NT$5 / NT$10', r'a $x$ b', r'\( 沒有結尾', r'$$ 沒有結尾', r'\ce{H2O', r'\\(x\\)', '']) {
        expect(formulas(s), isEmpty, reason: s);
        expect(splitMath(s).map((p) => p.source).join(), s);
      }
    });

    test('keeps every character of the source', () {
      const s = r'甲 \(a\) 乙 $$b$$ 丙 \ce{CO2} 丁';
      expect(splitMath(s).map((p) => p.source).join(), s);
    });

    test('refuses macro definitions, boxes, links and very long formulas', () {
      for (final s in [r'\(\def\a{\a\a}\a\)', r'\(\newcommand{\x}{y}\)', r'\(\rule{999em}{999em}\)', r'\(\href{https://x}{y}\)']) {
        expect(formulas(s), isEmpty, reason: s);
      }
      expect(formulas('\\(${'x' * (mathMaxFormulaChars + 1)}\\)'), isEmpty);
      expect(formulas(r'\(x\)' * 100).length, mathMaxFormulas);
    });
  });

  group('ceToTex', () {
    const cases = {
      'H2O': r'\mathrm{H}_{2}\mathrm{O}',
      'Na+': r'\mathrm{Na}^{+}',
      'SO4^2-': r'\mathrm{SO}_{4}^{2-}',
      'Fe^{3+}': r'\mathrm{Fe}^{3+}',
      '^{14}C': r'{}^{14}\mathrm{C}',
      '2H2 + O2 -> 2H2O': r'2\,\mathrm{H}_{2} + \mathrm{O}_{2} \longrightarrow 2\,\mathrm{H}_{2}\mathrm{O}',
      'A <=> B': r'\mathrm{A} \rightleftharpoons \mathrm{B}',
      'Ca(OH)2': r'\mathrm{Ca}(\mathrm{OH})_{2}',
      'NaCl(aq)': r'\mathrm{NaCl}\,\mathrm{(aq)}',
      'CH3-CH3': r'\mathrm{CH}_{3}{-}\mathrm{CH}_{3}',
      'CuSO4*5H2O': r'\mathrm{CuSO}_{4}{\cdot}5\mathrm{H}_{2}\mathrm{O}',
    };
    cases.forEach((ce, tex) => test(ce, () => expect(ceToTex(ce), tex)));

    test('expands inside a formula', () => expect(expandChemistry(r'x = \ce{O2}'), r'x = {\mathrm{O}_{2}}'));
  });

  group('MathText', () {
    testWidgets('plain text stays one ordinary Text', (tester) async {
      await tester.pumpWidget(host(const MathText(r'價格 $100', textKey: ValueKey('t'))));
      expect(tester.widget<Text>(find.byKey(const ValueKey('t'))).data, r'價格 $100');
      expect(find.byType(Math), findsNothing);
    });

    // Fractions, roots, scripts, chemistry and arrows all typeset (nothing falls back to the source).
    for (final tex in [
      r'\(\frac{a+1}{b}\)',
      r'\(\sqrt[3]{x^2+y_1}\)',
      r'\[\sum_{i=1}^{n} i = \frac{n(n+1)}{2}\]',
      r'\ce{SO4^2- + Ba^2+ -> BaSO4 v}',
      r'\ce{^{14}_{6}C} 與 \ce{CuSO4*5H2O}',
      r'\ce{2H2(g) + O2(g) ->[點火] 2H2O(l)}',
      r'\ce{N2 + 3H2 <=>[Fe][400 C] 2NH3}',
    ]) {
      testWidgets('typesets $tex', (tester) async {
        await tester.pumpWidget(host(MathText(tex)));
        expect(tester.takeException(), isNull);
        expect(find.byType(Math), findsWidgets);
        // The fallback is a Text holding the source.
        expect(find.byWidgetPredicate((w) => w is Text && (w.data?.contains(r'\') ?? false)), findsNothing);
      });
    }

    testWidgets('a formula that does not parse is shown as typed', (tester) async {
      await tester.pumpWidget(host(const MathText(r'\(\frac{1\)')));
      expect(tester.takeException(), isNull);
      expect(find.text(r'\(\frac{1\)'), findsOneWidget);
    });

    testWidgets('a very wide formula shrinks to the line', (tester) async {
      await tester.pumpWidget(host(MathText('\\(${'a+' * 200}a\\)')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('can be measured inside intrinsic layouts (vote bars, projector table)', (tester) async {
      const s = r'答案 \(\sqrt{\frac{1}{2}}\) 與 \ce{H2O ->[heat] O2}';
      await tester.pumpWidget(
        host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [Expanded(child: MathText(s))],
                ),
              ),
              const IntrinsicWidth(child: MathText(s)),
              Table(
                columnWidths: const {0: FlexColumnWidth(), 1: IntrinsicColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: const [
                  TableRow(children: [MathText(s), Text('3')]),
                ],
              ),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('where formulas are shown', () {
    Widget app(Widget child) => MaterialApp(
      theme: AppTheme.light(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('vote bars with roots and arrows in the options', (tester) async {
      await tester.pumpWidget(
        app(
          const VoteBars(
            options: [
              ActivityOption(id: 'a', label: r'\(\sqrt{2}\)', isCorrect: true),
              ActivityOption(id: 'b', label: r'\ce{A ->[heat] B}'),
            ],
            counts: {'a': 1},
            answered: 1,
            showCorrect: true,
            mine: {'a'},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNWidgets(2));
    });

    testWidgets('the projector prompt shrinks to its height', (tester) async {
      await tester.pumpWidget(
        app(
          AutoFitText(
            '${r'\[\frac{a}{b}\]'}\n' * 6,
            textKey: const ValueKey('p'),
            style: const TextStyle(fontSize: 40),
            minFontSize: 18,
            maxHeight: 120,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(AutoFitText)).height, lessThanOrEqualTo(120));
      expect(find.byKey(const ValueKey('p')), findsOneWidget);
    });

    testWidgets('the editor preview appears once a formula is typed', (tester) async {
      final prompt = TextEditingController(text: '多少錢？');
      addTearDown(prompt.dispose);
      await tester.pumpWidget(app(MathPreview(texts: [(controller: prompt, caption: null)])));
      expect(find.byType(Math), findsNothing);
      prompt.text = r'求 \(x^2\)';
      await tester.pump();
      expect(find.byType(Math), findsOneWidget);
    });
  });
}
