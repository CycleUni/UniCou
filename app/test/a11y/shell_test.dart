import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/theme/app_colors.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

/// The frame around every page (sidebar, rail) and the first-steps card, where large text and contrast failed.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> home(WidgetTester tester, Size size, {double text = 1, bool en = false, String location = '/home'}) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = await signedInApi(courseRoutes());
    if (en) api.language = LanguagePref.en;
    await bootApp(tester, api, location: location, size: size);
  }

  testWidgets('the desktop sidebar holds text at twice the size', (tester) async {
    await home(tester, const Size(1280, 900), text: 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the first-steps card fits a 320 px phone in English at twice the text size', (tester) async {
    await home(tester, const Size(320, 4000), text: 2, en: true, location: '/courses');
    expect(find.byKey(const ValueKey('onboarding-card')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the rail labels have enough contrast, in light and dark', (tester) async {
    // Read from the styles: at 11 px textContrastGuideline measures the blurred edges of the letters (3.84 for a real 6.9).
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
      return x > y ? x / y : y / x;
    }

    for (final brightness in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await home(tester, const Size(820, 1180));
      final labels = find.descendant(of: find.byType(URail), matching: find.byType(Text));
      expect(labels, findsAtLeast(3));
      for (final e in labels.evaluate()) {
        final label = e.widget as Text;
        expect(contrast(label.style!.color!, e.appColors.palette.paper), greaterThanOrEqualTo(4.5), reason: '${label.data} $brightness');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
