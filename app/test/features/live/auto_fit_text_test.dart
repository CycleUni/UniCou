import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/live/auto_fit_text.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import 'projector_test.dart' show openProjector;

Widget _box(String text, {double maxHeight = 120}) => Align(
  alignment: Alignment.topLeft,
  child: SizedBox(
    width: 400,
    child: AutoFitText(
      text,
      textKey: const ValueKey('t'),
      style: const TextStyle(fontSize: 40, height: 1.3),
      minFontSize: 16,
      maxHeight: maxHeight,
    ),
  ),
);

double _size(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('t'))).style!.fontSize!;

void main() {
  testWidgets('short text keeps its size', (tester) async {
    await pumpApp(tester, _box('短題目'));
    expect(_size(tester), 40);
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets('long text shrinks to fit without scrolling', (tester) async {
    await pumpApp(tester, _box('這是一段比較長的題目，' * 6));
    expect(_size(tester), lessThan(40));
    expect(_size(tester), greaterThanOrEqualTo(16));
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('t'))).height, lessThanOrEqualTo(120));
  });

  testWidgets('text that does not fit even at the floor scrolls', (tester) async {
    await pumpApp(tester, _box('這是一段非常長的題目，' * 80));
    expect(_size(tester), 16);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });

  testWidgets('projector: a long prompt and long option texts shrink or wrap, never ellipsis, never overflow', (tester) async {
    final longOption = '這是一個非常長的選項文字，需要完整顯示在投影幕上而不是被截斷成兩行' * 2;
    final api = await signedInApi(
      activityRoutes(
        activity: {
          ...activityJson(status: 'open'),
          'items': [
            itemJson(
              prompt: '這是一段很長的題目，' * 20,
              options: [for (var i = 1; i <= 6; i++) optionJson('o$i', i == 1 ? longOption : '選項 $i', correct: i == 1)],
            ),
          ],
        },
        stats: statsJson(o1: 3, o2: 1),
      ),
    );
    await openProjector(tester, api, liveActivity(withKey: true));
    final prompt = tester.widget<Text>(find.byKey(const ValueKey('projector-prompt')));
    expect(prompt.style!.fontSize, lessThan(28));
    final option = tester.widget<Text>(find.text(longOption));
    expect(option.overflow, isNot(TextOverflow.ellipsis));
    expect(option.maxLines, isNull);
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
