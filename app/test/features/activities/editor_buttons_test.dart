import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;
import '../questions/questions_test.dart' show SetBackend;

/// The save buttons of both question editors, with real fonts: every label whole, inside the window and big enough to tap.
void main() {
  setUpAll(loadLayoutFonts);

  for (final (name, path, buttons) in [
    ('course', '/courses/c1/activities/new', ['act-cancel', 'act-save-draft', 'act-save-next', 'act-save']),
    ('set', '/questions/s1/edit', ['qedit-save-next', 'qedit-save']),
  ]) {
    for (final lang in [LanguagePref.zhTw, LanguagePref.en]) {
      for (final (width, scale) in [(320.0, 1.0), (320.0, 2.0), (390.0, 1.0), (390.0, 2.0)]) {
        testWidgets('$name: ${lang.name}, ${width.toInt()} px, text x$scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final handle = tester.ensureSemantics();
          final api = (await signedInApi({...courseRoutes(), ...activityRoutes(), ...SetBackend().routes()}))..language = lang;
          await bootApp(tester, api, location: path, size: Size(width, 3000));
          await tester.ensureVisible(find.byKey(ValueKey(buttons.last)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final k in buttons) {
            final button = find.byKey(ValueKey(k));
            final r = tester.getRect(button);
            expect(r.left >= 0 && r.right <= width, isTrue, reason: '$k $r');
            final label = find.descendant(of: button, matching: find.byType(RichText)).last;
            expect(tester.renderObject<RenderParagraph>(label).didExceedMaxLines, isFalse, reason: k);
          }
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          handle.dispose();
        });
      }
    }
  }
}
