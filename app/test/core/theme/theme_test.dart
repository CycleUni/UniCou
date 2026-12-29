import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart'; // legacy re-export must keep working
import 'package:unicou_app/core/theme/app_colors.dart';
import 'package:unicou_app/core/theme/component_themes.dart';
import 'package:unicou_app/core/theme/tokens.dart';
import 'package:unicou_app/core/theme/typography.dart';
import 'package:unicou_app/core/theme/ui_metrics.dart';
import 'package:unicou_app/features/timetable/course_colors.dart';

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('light, dark, class-time and projector themes build, flat and untinted', () {
    for (final t in [AppTheme.light(), AppTheme.dark(), AppTheme.classTime(), AppTheme.projector()]) {
      expect(t.useMaterial3, isTrue);
      expect(t.extension<AppColors>(), isNotNull);
      expect(t.colorScheme.surfaceTint, Colors.transparent);
      expect(t.colorScheme.shadow, Colors.transparent);
      expect(t.cardTheme.elevation, 0);
      expect(t.appBarTheme.elevation, 0);
      expect(t.appBarTheme.scrolledUnderElevation, 0);
      expect(t.dialogTheme.elevation, 0);
      expect(t.bottomSheetTheme.elevation, 0);
      expect(t.snackBarTheme.elevation, 0);
      expect(t.floatingActionButtonTheme.elevation, 0);
      expect(t.floatingActionButtonTheme.highlightElevation, 0);
      expect(t.extension<UiMetrics>(), isNotNull);
      expect(t.splashFactory, NoSplash.splashFactory);
    }
    expect(AppTheme.light().brightness, Brightness.light);
    expect(AppTheme.dark().brightness, Brightness.dark);
    expect(AppTheme.light().scaffoldBackgroundColor, const Color(0xFFF7F5F0));
    expect(AppTheme.dark().scaffoldBackgroundColor, const Color(0xFF181716));
    expect(AppTheme.classTime().scaffoldBackgroundColor, const Color(0xFF17263A));
    // Not lighter than it needs to be: a projector cannot darken the wall.
    expect(AppTheme.projector().scaffoldBackgroundColor.computeLuminance(), lessThan(0.012));
    expect(AppTheme.projector().colorScheme.onSurface, Colors.white);
    expect(AppTheme.projector().filledButtonTheme.style?.minimumSize?.resolve({})?.height, AppTheme.projectorMinTarget);
    expect(AppTheme.projector().dividerTheme.thickness, 2);
  });

  test('radii: card 8, dialog 12, button and input 6, no pills', () {
    final t = AppTheme.light();
    RoundedRectangleBorder rr(ShapeBorder? s) => s! as RoundedRectangleBorder;
    expect(rr(t.cardTheme.shape).borderRadius, BorderRadius.circular(8));
    expect(rr(t.dialogTheme.shape).borderRadius, BorderRadius.circular(12));
    expect(rr(t.filledButtonTheme.style!.shape!.resolve({})).borderRadius, BorderRadius.circular(6));
    expect(rr(t.outlinedButtonTheme.style!.shape!.resolve({})).borderRadius, BorderRadius.circular(6));
    expect(rr(t.floatingActionButtonTheme.shape).borderRadius, BorderRadius.circular(6));
    expect(rr(t.chipTheme.shape).borderRadius, BorderRadius.circular(6));
    expect(rr(t.snackBarTheme.shape).borderRadius, BorderRadius.circular(6));
    expect(t.filledButtonTheme.style?.minimumSize?.resolve({})?.height, 48);
  });

  test('inputs default to underline; boxed variant is an outline', () {
    final t = AppTheme.light();
    final i = t.inputDecorationTheme;
    expect(i.border, isA<UnderlineInputBorder>());
    expect(i.filled, isFalse);
    expect((i.focusedBorder! as UnderlineInputBorder).borderSide.width, 2);
    expect((i.focusedBorder! as UnderlineInputBorder).borderSide.color, AppTokens.light.accent);
    expect((i.errorBorder! as UnderlineInputBorder).borderSide.color, AppColors.light.danger);
    expect((i.enabledBorder! as UnderlineInputBorder).borderSide.width, 1);
    expect((i.enabledBorder! as UnderlineInputBorder).borderSide.color, AppTokens.light.lineStrong);
  });

  testWidgets('BoxedFields switches to boxed, filled fields', (tester) async {
    late InputDecorationThemeData plain, boxed;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) {
            plain = Theme.of(context).inputDecorationTheme;
            return BoxedFields(
              child: Builder(
                builder: (context) {
                  boxed = Theme.of(context).inputDecorationTheme;
                  return const SizedBox();
                },
              ),
            );
          },
        ),
      ),
    );
    expect(plain.border, isA<UnderlineInputBorder>());
    expect(boxed.border, isA<OutlineInputBorder>());
    expect(boxed.filled, isTrue);
  });

  test('typography: serif display/headline headings, sans titles and body, tabular figures', () {
    final t = AppTheme.light().textTheme;
    for (final s in [t.displayLarge, t.headlineMedium, t.headlineSmall]) {
      expect(s!.fontFamily, 'NotoSerifTC');
      expect(s.fontFamilyFallback, contains('NotoSansTC'));
    }
    for (final s in [
      t.titleLarge,
      t.titleMedium,
      t.titleSmall,
      t.bodyLarge,
      t.bodyMedium,
      t.bodySmall,
      t.labelLarge,
      t.labelMedium,
      t.labelSmall,
    ]) {
      expect(s!.fontFamily, isNull);
      expect(s.fontFamilyFallback, contains('NotoSansTC'));
    }
    // Figures are sans at any size and keep everything else of the style.
    final n = t.headlineMedium!.copyWith(color: const Color(0xFF123456), letterSpacing: 4).numerals;
    expect(n.fontFamily, isNull);
    expect(n.fontFamilyFallback, contains('NotoSansTC'));
    expect((n.fontSize, n.fontWeight, n.letterSpacing), (25, FontWeight.w700, 4));
    expect(n.color, const Color(0xFF123456));
    expect(n.fontFeatures, contains(const FontFeature.tabularFigures()));
    expect(t.bodyMedium!.numerals, same(t.bodyMedium));
    expect(t.bodyMedium!.fontFeatures, contains(const FontFeature.tabularFigures()));
    expect(t.bodyMedium!.fontSize, 14);
    expect(t.bodySmall!.fontSize, 12);
    expect(t.headlineSmall!.fontSize, inInclusiveRange(22, 28));
    expect(t.titleMedium!.fontSize, inInclusiveRange(16, 18));
  });

  testWidgets('context.appColors resolves from the theme', (tester) async {
    late AppColors seen;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) {
            seen = context.appColors;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen.danger, AppColors.dark.danger);
    expect(seen.paper, AppTokens.dark.paper);
  });

  test('semantic colours: text on soft >= 4.5, colour on soft and paper >= 3 (icons / borders)', () {
    for (final (name, c) in [
      ('light', AppColors.light),
      ('dark', AppColors.dark),
      ('class time', AppColors.classTime),
      ('projector', AppColors.projector),
    ]) {
      final pairs = {
        'success': (c.successContainer, c.onSuccessContainer, c.success),
        'warning': (c.warningContainer, c.onWarningContainer, c.warning),
        'caution': (c.cautionContainer, c.onCautionContainer, c.caution),
        'danger': (c.dangerContainer, c.onDangerContainer, c.danger),
        'info': (c.infoContainer, c.onInfoContainer, c.info),
      };
      pairs.forEach((k, v) {
        expect(contrast(v.$2, v.$1), greaterThanOrEqualTo(4.5), reason: '$name $k onSoft on soft');
        expect(contrast(v.$2, c.paper), greaterThanOrEqualTo(4.5), reason: '$name $k onSoft on paper');
        expect(contrast(v.$3, v.$1), greaterThanOrEqualTo(3.0), reason: '$name $k colour on soft');
        expect(contrast(v.$3, c.paper), greaterThanOrEqualTo(3.0), reason: '$name $k colour on paper');
        expect(contrast(v.$3, c.card), greaterThanOrEqualTo(3.0), reason: '$name $k colour on card');
      });
      // Aliases.
      expect(c.onDangerSoft, c.onDangerContainer);
    }
  });

  test('caution is distinguishable from brick', () {
    expect(AppColors.light.caution, isNot(AppTokens.light.brick));
    expect(AppColors.dark.caution, isNot(AppTokens.dark.brick));
  });

  test('palette contrast: text, accent, brick, interactive edges', () {
    for (final (name, p) in [
      ('light', AppTokens.light),
      ('dark', AppTokens.dark),
      ('class time', AppTokens.classTime),
      ('projector', AppTokens.projector),
    ]) {
      for (final ground in [p.paper, p.card, p.raised]) {
        expect(contrast(p.ink, ground), greaterThanOrEqualTo(4.5), reason: '$name ink');
        expect(contrast(p.inkSoft, ground), greaterThanOrEqualTo(4.5), reason: '$name inkSoft');
        expect(contrast(p.muted, ground), greaterThanOrEqualTo(4.5), reason: '$name muted');
        expect(contrast(p.accent, ground), greaterThanOrEqualTo(4.5), reason: '$name accent');
        expect(contrast(p.brick, ground), greaterThanOrEqualTo(4.5), reason: '$name brick');
        expect(contrast(p.lineStrong, ground), greaterThanOrEqualTo(3.0), reason: '$name lineStrong');
      }
      expect(contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5), reason: '$name onAccent');
      expect(contrast(p.onAccent, p.accentInk), greaterThanOrEqualTo(4.5), reason: '$name onAccent on accentInk');
      expect(contrast(p.accent, p.accentSoft), greaterThanOrEqualTo(4.5), reason: '$name accent on soft');
      expect(contrast(p.onBrickSoft, p.brickSoft), greaterThanOrEqualTo(4.5), reason: '$name brickSoft');
      expect(contrast(p.onInverse, p.inverse), greaterThanOrEqualTo(4.5), reason: '$name snackbar');
    }
    // line is decorative only; deliberately faint.
    expect(contrast(AppTokens.light.line, AppTokens.light.paper), lessThan(3.0));
  });

  test('course hues: 10 pigments, usable as strip and small accent in both modes', () {
    expect(courseHues, hasLength(10));
    final l = AppTokens.light, d = AppTokens.dark;
    for (final h in courseHues) {
      expect(contrast(Colors.white, h.spine), greaterThanOrEqualTo(3.0));
      expect(contrast(h.spine, l.paper), greaterThanOrEqualTo(3.0));
      expect(contrast(h.spine, l.card), greaterThanOrEqualTo(3.0));
      expect(contrast(h.spine, h.tint), greaterThanOrEqualTo(3.0));
      expect(contrast(l.ink, h.tint), greaterThanOrEqualTo(4.5));
      expect(contrast(h.spineDark, d.paper), greaterThanOrEqualTo(3.0));
      expect(contrast(h.spineDark, d.card), greaterThanOrEqualTo(3.0));
      expect(contrast(h.spineDark, h.tintDark), greaterThanOrEqualTo(3.0));
      expect(contrast(d.ink, h.tintDark), greaterThanOrEqualTo(4.5));
      expect(h.spineOf(Brightness.light), h.spine);
      expect(h.tintOf(Brightness.dark), h.tintDark);
      // Low chroma: pigments, not neon.
      expect(HSLColor.fromColor(h.spine).saturation, lessThanOrEqualTo(0.65));
    }
    expect({for (final h in courseHues) h.spine}, hasLength(10));
  });

  test('course colour index is stable and in range', () {
    expect(courseColorIndex('course-1'), courseColorIndex('course-1'));
    expect(courseColorIndex(''), 0);
    // Pinned values guard against changing the hash (a course must keep its colour).
    expect(courseColorIndex('a'), 97 % courseHues.length);
    for (final id in ['x', 'abc', 'f47ac10b-58cc-4372-a567-0e02b2c3d479']) {
      expect(courseColorIndex(id), inInclusiveRange(0, courseHues.length - 1));
    }
    expect(courseHue('a'), courseHues[courseColorIndex('a')]);
  });

  testWidgets('courseScheme / courseColors work in both brightnesses', (tester) async {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) {
              final cs = courseScheme(context, 'c1');
              final cc = courseColors(context, 'c1');
              expect(cc.accent, cs.primary);
              expect(contrast(cs.onPrimary, cs.primary), greaterThanOrEqualTo(3.0));
              expect(contrast(cc.foreground, cc.background), greaterThanOrEqualTo(4.5));
              return const SizedBox();
            },
          ),
        ),
      );
    }
  });

  testWidgets('chip labels keep the theme style whether or not the chip resolves it by state', (tester) async {
    for (final (theme, tokens) in [(AppTheme.light(), AppTokens.light), (AppTheme.dark(), AppTokens.dark)]) {
      for (final (chip, color) in <(Widget, Color)>[
        (const Chip(label: Text('X')), tokens.ink),
        (ActionChip(onPressed: () {}, label: const Text('X')), tokens.ink),
        (ChoiceChip(selected: false, onSelected: (_) {}, label: const Text('X')), tokens.ink),
        (ChoiceChip(selected: true, onSelected: (_) {}, label: const Text('X')), tokens.accent),
      ]) {
        // A fresh app per case: no theme-change animation in between.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: theme,
            home: Scaffold(body: Center(child: chip)),
          ),
        );
        final style = tester.widget<RichText>(find.descendant(of: find.byWidget(chip), matching: find.byType(RichText)).last).text.style!;
        expect(style.color, color, reason: '${chip.runtimeType} in ${theme.brightness}');
        expect(style.fontSize, theme.textTheme.labelLarge!.fontSize);
        expect(style.height, theme.textTheme.labelLarge!.height);
      }
    }
  });
}
