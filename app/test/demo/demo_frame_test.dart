import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/demo/demo_frame.dart';

void main() {
  Widget frame(LanguagePref pref) => ProviderScope(
    overrides: [initialLanguageProvider.overrideWithValue(pref), languageStoreProvider.overrideWithValue(MemoryLanguageStore())],
    child: const DemoFrame(child: SizedBox.expand()),
  );

  testWidgets('the strip says 示範模式 in Chinese', (tester) async {
    await tester.pumpWidget(frame(LanguagePref.zhTw));
    expect(find.text('示範模式'), findsOneWidget);
  });

  testWidgets('the strip says Demo mode in English, and follows a change of language', (tester) async {
    await tester.pumpWidget(frame(LanguagePref.en));
    expect(find.text('Demo mode'), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(DemoFrame)));
    await container.read(languageProvider.notifier).set(LanguagePref.zhTw);
    await tester.pump();
    expect(find.text('示範模式'), findsOneWidget);
    expect(find.text('Demo mode'), findsNothing);
  });

  test('?banner=0 and its spellings hide the strip; anything else shows it', () {
    for (final v in ['0', 'off', 'false', 'no', 'hide', 'OFF']) {
      expect(showDemoBanner({'banner': v}), isFalse, reason: v);
    }
    expect(showDemoBanner({}), isTrue);
    expect(showDemoBanner({'lang': 'en'}), isTrue);
    expect(showDemoBanner({'banner': '1'}), isTrue);
  });
}
