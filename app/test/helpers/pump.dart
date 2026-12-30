import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/network/retry_policy.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

/// Breakpoint widths used by golden tests (SDD §17.2): phone, tablet portrait, desktop.
const goldenWidths = {'compact': 390.0, 'medium': 800.0, 'large': 1280.0};

/// Pump [child] inside a localised MaterialApp at a logical size, optionally with a text scale.
Future<void> pumpApp(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
  double textScale = 1,
  List<Override> overrides = const [],
  bool settle = true,
}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      retry: appRetry,
      overrides: overrides,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'TW'),
        supportedLocales: supportedLocales,
        localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child,
          ),
        ),
      ),
    ),
  );
  // Spinners never settle; screens showing one pass settle: false.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// Opens the sheet of the class page's other tools and brings [tool] into reach: from its one line, or on a wide window from
/// the tool's name.
Future<void> showTool(WidgetTester tester, String tool) async {
  final line = find.byKey(const ValueKey('class-tools-open'));
  final entry = line.evaluate().isEmpty ? find.byKey(ValueKey('open-$tool')) : line;
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(ValueKey(tool)));
  await tester.pumpAndSettle();
}
