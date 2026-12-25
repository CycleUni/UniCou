import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../questions/questions_test.dart' show SetBackend;

/// The same guidelines as test/a11y, on both editors of a new question. The window is tall: nothing is cut by scrolling.
void main() {
  for (final (path, save) in [('/courses/c1/activities/new', 'act-save-next'), ('/questions/s1/edit', 'qedit-save-next')]) {
    testWidgets('$path is accessible', (tester) async {
      final handle = tester.ensureSemantics();
      final api = await signedInApi({...courseRoutes(), ...activityRoutes(), ...SetBackend().routes()});
      await bootApp(tester, api, location: path, size: const Size(390, 3000));
      expect(find.byKey(ValueKey(save)), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
