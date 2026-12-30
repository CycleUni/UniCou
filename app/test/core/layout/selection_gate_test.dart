import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/list_detail.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/media_viewer.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

const _desktopPlatforms = TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux});

/// Minimal 1x1 transparent PNG for testing [Zoomable] / [MediaViewer].
final _png1x1 = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _RootSelectionScope extends InheritedWidget {
  const _RootSelectionScope({required this.page, required super.child});

  final Widget page;

  static Widget of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_RootSelectionScope>()!.page;

  @override
  bool updateShouldNotify(_RootSelectionScope oldWidget) => oldWidget.page != page;
}

class _TestRootSelectionOverlay extends StatefulWidget {
  const _TestRootSelectionOverlay({required this.child, this.wrapWithSiteNotice = false});

  final Widget child;
  final bool wrapWithSiteNotice;

  @override
  State<_TestRootSelectionOverlay> createState() => _TestRootSelectionOverlayState();
}

class _TestRootSelectionOverlayState extends State<_TestRootSelectionOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) {
      final page = UPageSelection(child: _RootSelectionScope.of(context));
      return widget.wrapWithSiteNotice
          ? UNoticeDock(
              notice: const UNotice(key: ValueKey('docked-notice'), message: Text('Notice floating text')),
              child: page,
            )
          : page;
    },
  );

  @override
  Widget build(BuildContext context) => _RootSelectionScope(
    page: widget.child,
    child: Overlay(initialEntries: [_entry]),
  );
}

class _ClipboardSpy {
  String text = '';

  void install() {
    text = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>?;
        text = (args?['text'] as String?) ?? '';
      }
      if (call.method == 'Clipboard.getData') {
        return <String, Object?>{'text': text};
      }
      return null;
    });
  }

  void dispose() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
  }
}

Future<String> _copyFrom(WidgetTester tester, _ClipboardSpy spy, Finder regionFinder) async {
  spy.text = '';
  final region = tester.state<SelectableRegionState>(regionFinder);
  region.contextMenuButtonItems.where((i) => i.type == ContextMenuButtonType.copy).firstOrNull?.onPressed?.call();
  await tester.pump();
  return spy.text;
}

Future<void> _mouseDrag(WidgetTester tester, Offset from, Offset to) async {
  final pointer = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump();
  const steps = 6;
  for (var i = 1; i <= steps; i++) {
    await pointer.moveTo(Offset.lerp(from, to, i / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await pointer.up();
  await tester.pumpAndSettle();
}

Future<void> _dragAcrossFinder(WidgetTester tester, Finder finder) async {
  final rect = tester.getRect(finder);
  await _mouseDrag(tester, Offset(rect.left + 2, rect.center.dy), Offset(rect.right - 2, rect.center.dy));
}

Widget _app({required Widget home, bool withDock = false}) => MaterialApp(
  theme: AppTheme.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (_, child) => _TestRootSelectionOverlay(wrapWithSiteNotice: withDock, child: child ?? const SizedBox.shrink()),
  home: home,
);

void main() {
  final spy = _ClipboardSpy();

  setUp(() => spy.install());
  tearDown(() {
    hideToast();
    spy.dispose();
  });

  testWidgets('dialog over page: selects only dialog text, barrier selects nothing, closing restores page selection', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1024, 768);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        home: UPage(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('BACKGROUND PAGE TEXT', key: ValueKey('bg-text')),
              Builder(
                builder: (context) => UButton(
                  key: const ValueKey('open-dlg'),
                  onPressed: () => showUDialog<void>(
                    context: context,
                    builder: (ctx) => UDialog(
                      title: const Text('Dialog Title'),
                      content: const Text('ACTIVE DIALOG TEXT', key: ValueKey('dlg-text')),
                      actions: [
                        UButton.quiet(
                          key: const ValueKey('close-dlg'),
                          onPressed: () => Navigator.of(ctx).pop(),
                          label: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                  label: const Text('Open'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final regionFinder = find.byType(SelectableRegion).first;

    // Select background text before opening the dialog.
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('bg-text')));
    expect(await _copyFrom(tester, spy, regionFinder), contains('BACKGROUND'));

    // Open the dialog: prior selection on the page behind must be cleared.
    await tester.tap(find.byKey(const ValueKey('open-dlg')));
    await tester.pumpAndSettle();
    expect(await _copyFrom(tester, spy, regionFinder), isEmpty);

    // Drag across the dialog text: only the dialog text is selected.
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('dlg-text')));
    final dlgCopied = await _copyFrom(tester, spy, regionFinder);
    expect(dlgCopied, contains('DIALOG'));
    expect(dlgCopied, isNot(contains('BACKGROUND')));

    // Drag across the dimmed barrier (where the background text sits): nothing is selected.
    final bgRect = tester.getRect(find.byKey(const ValueKey('bg-text')));
    await _mouseDrag(tester, Offset(bgRect.left + 2, bgRect.center.dy), Offset(bgRect.right - 2, bgRect.center.dy));
    final barrierCopied = await _copyFrom(tester, spy, regionFinder);
    expect(barrierCopied, isNot(contains('BACKGROUND')));

    // Close the dialog (tap barrier if still open or tap Close button).
    final closeBtn = find.byKey(const ValueKey('close-dlg'));
    if (closeBtn.evaluate().isNotEmpty) {
      await tester.tap(closeBtn);
      await tester.pumpAndSettle();
    }

    // Background page text is selectable again.
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('bg-text')));
    expect(await _copyFrom(tester, spy, regionFinder), contains('BACKGROUND'));
  }, variant: _desktopPlatforms);

  testWidgets('nested dialog over dialog: selects only top dialog text and restores first dialog after close', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1024, 768);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        home: UPage(
          body: Builder(
            builder: (context) => UButton(
              key: const ValueKey('open-d1'),
              onPressed: () => showUDialog<void>(
                context: context,
                builder: (ctx1) => UDialog(
                  title: const Text('First'),
                  content: const Text('FIRST DIALOG CONTENT', key: ValueKey('d1-text')),
                  actions: [
                    UButton(
                      key: const ValueKey('open-d2'),
                      onPressed: () => showUDialog<void>(
                        context: ctx1,
                        builder: (ctx2) => UDialog(
                          title: const Text('Second'),
                          content: const Text('SECOND DIALOG CONTENT', key: ValueKey('d2-text')),
                          actions: [
                            UButton.quiet(
                              key: const ValueKey('close-d2'),
                              onPressed: () => Navigator.of(ctx2).pop(),
                              label: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                      label: const Text('Open Second'),
                    ),
                  ],
                ),
              ),
              label: const Text('Open First'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final regionFinder = find.byType(SelectableRegion).first;

    await tester.tap(find.byKey(const ValueKey('open-d1')));
    await tester.pumpAndSettle();
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('d1-text')));
    expect(await _copyFrom(tester, spy, regionFinder), contains('FIRST'));

    await tester.tap(find.byKey(const ValueKey('open-d2')));
    await tester.pumpAndSettle();
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('d2-text')));
    final d2Copied = await _copyFrom(tester, spy, regionFinder);
    expect(d2Copied, contains('SECOND'));
    expect(d2Copied, isNot(contains('FIRST')));

    await tester.tap(find.byKey(const ValueKey('close-d2')));
    await tester.pumpAndSettle();
    await _dragAcrossFinder(tester, find.byKey(const ValueKey('d1-text')));
    final d1Again = await _copyFrom(tester, spy, regionFinder);
    expect(d1Again, contains('FIRST'));
    expect(d1Again, isNot(contains('SECOND')));
  }, variant: _desktopPlatforms);

  testWidgets('sheet over page: mouse drag selects sheet text without dismissing; touch swipe-down dismisses', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1024, 768);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        home: UPage(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('UNDERLYING PAGE COPY', key: ValueKey('bg-text')),
              Builder(
                builder: (context) => UButton(
                  key: const ValueKey('open-sheet'),
                  onPressed: () => showUSheet<void>(
                    context: context,
                    builder: (_) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: SizedBox(
                        width: 400,
                        height: 220,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('SHEET FIRST LINE TEXT', key: ValueKey('sheet-line-1')),
                            SizedBox(height: 16),
                            Text('SHEET SECOND LINE TEXT', key: ValueKey('sheet-line-2')),
                          ],
                        ),
                      ),
                    ),
                  ),
                  label: const Text('Open Sheet'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final regionFinder = find.byType(SelectableRegion).first;

    await tester.tap(find.byKey(const ValueKey('open-sheet')));
    await tester.pumpAndSettle();

    // Vertical mouse drag across two lines must select text and keep the sheet open.
    final line1 = tester.getRect(find.byKey(const ValueKey('sheet-line-1')));
    final line2 = tester.getRect(find.byKey(const ValueKey('sheet-line-2')));
    await _mouseDrag(tester, Offset(line1.left + 2, line1.center.dy), Offset(line2.right - 2, line2.center.dy + 80));
    expect(find.byKey(const ValueKey('sheet-line-1')), findsOneWidget);
    final sheetCopied = await _copyFrom(tester, spy, regionFinder);
    expect(sheetCopied, contains('SHEET'));
    expect(sheetCopied, isNot(contains('UNDERLYING')));

    // Touch swipe-down still dismisses the sheet.
    final touch = await tester.startGesture(line1.center, kind: PointerDeviceKind.touch);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await touch.moveBy(const Offset(0, 28));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await touch.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sheet-line-1')), findsNothing);
  }, variant: _desktopPlatforms);

  testWidgets('menu and MediaViewer over page do not select text behind them', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1024, 768);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        home: UPage(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('BEHIND OVERLAY TEXT', key: ValueKey('bg-text')),
              Builder(
                builder: (context) => UButton(
                  key: const ValueKey('open-menu'),
                  onPressed: () => showUMenuAt<String>(
                    context,
                    anchor: const Rect.fromLTWH(20, 20, 120, 40),
                    items: const [
                      UMenuItem(value: 'a', label: 'Menu Option Alpha'),
                      UMenuItem(value: 'b', label: 'Menu Option Beta'),
                    ],
                  ),
                  label: const Text('Menu'),
                ),
              ),
              Zoomable(
                data: _png1x1,
                label: 'Preview',
                builder: (_, open) => UButton(key: const ValueKey('open-viewer'), onPressed: open, label: const Text('Zoom')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final regionFinder = find.byType(SelectableRegion).first;

    // Open menu and drag across menu item text.
    await tester.tap(find.byKey(const ValueKey('open-menu')));
    await tester.pumpAndSettle();
    await _dragAcrossFinder(tester, find.text('Menu Option Alpha'));
    expect(await _copyFrom(tester, spy, regionFinder), isEmpty);

    // Dismiss menu with Escape or tapping outside.
    await tester.tapAt(const Offset(900, 700));
    await tester.pumpAndSettle();

    // Open MediaViewer and drag across where the background text sits.
    await tester.tap(find.byKey(const ValueKey('open-viewer')));
    await tester.pumpAndSettle();
    final bgRect = tester.getRect(find.byKey(const ValueKey('bg-text')));
    await _mouseDrag(tester, Offset(bgRect.left + 2, bgRect.center.dy), Offset(bgRect.right - 2, bgRect.center.dy));
    expect(await _copyFrom(tester, spy, regionFinder), isEmpty);
  }, variant: _desktopPlatforms);

  testWidgets('offstage ListDetail pane, floating notice, and toast do not leak selection to underlying page', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(480, 800);
    addTearDown(tester.view.reset);

    var showDetail = false;
    await tester.pumpWidget(
      _app(
        withDock: true,
        home: StatefulBuilder(
          builder: (context, setState) => UPage(
            body: Column(
              children: [
                UButton(
                  key: const ValueKey('toggle-detail'),
                  onPressed: () => setState(() => showDetail = !showDetail),
                  label: const Text('Toggle'),
                ),
                UButton(
                  key: const ValueKey('show-toast'),
                  onPressed: () => showToast(context, 'Toast message text'),
                  label: const Text('Toast'),
                ),
                Expanded(
                  child: ListDetail(
                    compactShowsDetail: showDetail,
                    list: const Align(
                      alignment: Alignment.topLeft,
                      child: Text('HIDDEN LIST PANE TEXT', key: ValueKey('list-text')),
                    ),
                    detail: const Align(
                      alignment: Alignment.topLeft,
                      child: Text('ACTIVE DETAIL PANE TEXT', key: ValueKey('detail-text')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch ListDetail to detail pane on compact viewport.
    await tester.tap(find.byKey(const ValueKey('toggle-detail')));
    await tester.pumpAndSettle();

    final regions = find.byType(SelectableRegion);
    // Page region is inside SiteNoticeFrame; dock has its own SelectableRegion.
    final pageRegion = find.descendant(of: find.byType(MaterialApp), matching: find.byType(SelectableRegion)).first;
    final detailRect = tester.getRect(find.byKey(const ValueKey('detail-text')));
    await _mouseDrag(tester, Offset(detailRect.left + 2, detailRect.center.dy), Offset(detailRect.right - 2, detailRect.center.dy));
    final detailCopied = await _copyFrom(tester, spy, pageRegion);
    expect(detailCopied, contains('DETAIL'));
    expect(detailCopied, isNot(contains('LIST')));

    // Drag across the docked notice card: must not pollute the page selection.
    await _dragAcrossFinder(tester, find.text('Notice floating text'));
    expect(regions.evaluate().length, greaterThanOrEqualTo(2));
    final noticeRegion = find.descendant(of: find.byKey(const ValueKey('docked-notice')), matching: find.byType(SelectableRegion));
    // Docked notice wraps UKeepClear in UPageSelection, so SelectableRegion is its ancestor inside _Docked.
    final dockRegion = find.ancestor(of: find.byKey(const ValueKey('docked-notice')), matching: find.byType(SelectableRegion)).first;
    expect(noticeRegion, findsNothing);
    expect(await _copyFrom(tester, spy, dockRegion), contains('Notice'));

    // Show toast and drag across it: must not leak into page selection.
    await tester.tap(find.byKey(const ValueKey('show-toast')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await _dragAcrossFinder(tester, find.text('Toast message text'));
    final toastRegion = find.ancestor(of: find.text('Toast message text'), matching: find.byType(SelectableRegion)).first;
    expect(await _copyFrom(tester, spy, toastRegion), contains('Toast'));
  }, variant: _desktopPlatforms);
}
