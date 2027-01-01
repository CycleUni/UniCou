// The monitor switch's subtitle in the exam editor is long and cut after some lines: what it turns on, and that it takes
// off no points, must be read on a phone. A file of its own: the App's fonts, once loaded, stay loaded.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;
import 'exam_fixtures.dart';

void main() {
  setUpAll(loadLayoutFonts);

  for (final (locale, turnsOn, takesNothing) in const [
    ('zh-TW', '可在考試防護設定中變更。', '不會自動扣分或交卷。'),
    ('en', 'can be changed under Exam environment security.', 'It never takes off points or hands in.'),
  ]) {
    testWidgets('$locale, 390 wide: what the monitor turns on and that it takes off nothing are not cut off', (tester) async {
      final api = await signedInApi(
        {...activityRoutes(), 'GET /activities/q1': (o) async => json(examJson(status: 'ready'))},
        me: {...meJson(), 'locale': locale},
      );
      if (locale == 'en') api.language = LanguagePref.en;
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(390, 4000));
      final hint = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byKey(const ValueKey('exam-monitor-setting-hint')), matching: find.byType(RichText)),
      );
      final text = hint.text.toPlainText();
      final all = TextPainter(text: hint.text, textDirection: hint.textDirection, textScaler: hint.textScaler, locale: hint.locale)
        ..layout(maxWidth: hint.constraints.maxWidth);
      addTearDown(all.dispose);
      final lines = all.computeLineMetrics();
      for (final sentence in [turnsOn, takesNothing]) {
        expect(text, contains(sentence));
        final end = text.indexOf(sentence) + sentence.length;
        final box = all.getBoxesForSelection(TextSelection(baseOffset: end - 1, extentOffset: end)).single;
        final line = lines.indexWhere((l) => box.toRect().center.dy < l.baseline + l.descent);
        // The last line that shows ends in the ellipsis: the sentence ends before it.
        expect(line, lessThan(hint.maxLines! - 1), reason: '$sentence ends on line ${line + 1} of ${lines.length}');
      }
    });
  }
}
