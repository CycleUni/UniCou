// The layout matrix: every recorded page × language × width × text size, with real content and real fonts; any RenderFlex
// overflow or exception fails. The data are what the local API answered (`node scripts/e2e/screens.mjs --record`), so a
// page shows what a class would show. One boot per page and language; the sizes are then changed on the running page.
//
// Ran as four files (one per language and role) so that `flutter test` spreads them over its workers.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/theme/web_fonts.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/timetable/timetable_page.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../helpers/ai_changes_fixtures.dart';
import '../helpers/fake_api.dart';
import '../helpers/fold.dart';

/// Phone (small, usual), tablet, desktop; the second height is tall, so lists build what is below the fold.
const _sizes = [Size(320, 568), Size(390, 844), Size(768, 1024), Size(1440, 900), Size(320, 4000), Size(768, 4000)];
const _scales = [1.0, 1.5, 2.0];

/// Foldables as measured (SDD §22.84) and iPads by their nominal sizes: a Pixel Fold open, closed on its side and open again half folded (the
/// panes meet at the fold), an iPad 11" on its side, a 13" upright; an iPhone Duo closed and half open. At the ends of the text sizes only.
const _more = [
  (Size(852, 883), false),
  (Size(970, 443), false),
  (Size(852, 883), true),
  (Size(1194, 834), false),
  (Size(1024, 1366), false),
  (duoClosed, false),
  (duoOpen, true),
];

/// Known problems, `<role>/<page>` → why it is skipped. Remove an entry with its fix; keep this empty otherwise.
const _known = <String, String>{};

/// The default test font draws every letter as a full square, which makes English twice as wide as it is.
Future<void> loadLayoutFonts() async {
  Future<ByteData> file(String name) async => ByteData.sublistView(await File('assets/fonts/$name').readAsBytes());
  final regular = await file('NotoSansTC-Regular.otf'), bold = await file('NotoSansTC-Bold.otf');
  for (final family in ['Roboto', webCjkFontFamily, webCjkFullFontFamily]) {
    await (FontLoader(family)
          ..addFont(Future.value(regular))
          ..addFont(Future.value(bold)))
        .load();
  }
  AppTypography.debugSans = 'Roboto';
  await (FontLoader(AppTypography.serif)..addFont(file('NotoSerifTC-Bold.otf'))).load();
}

/// The first lines of a layout error, with the widget and the place in lib/ that caused it.
String _brief(FlutterErrorDetails d) {
  final all = d.toString();
  final where = RegExp(r'\S+:file:///\S*?/(lib/\S+)').firstMatch(all) ?? RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(all);
  return '${d.exceptionAsString().split('\n').first} [${where?.group(1) ?? 'unknown place'}]';
}

/// Labels of buttons and segments that take a second line or are cut: at the usual text size a control says its name on one.
Iterable<String> _brokenLabels() sync* {
  final texts = find.descendant(of: find.byWidgetPredicate((w) => w is UButton || w is USegmented), matching: find.byType(RichText));
  for (final e in texts.evaluate()) {
    final p = e.renderObject;
    if (p is! RenderParagraph || !p.hasSize) continue;
    final text = p.text.toPlainText();
    final lines = p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.length)).map((b) => b.top.round()).toSet();
    if (lines.length > 1 || p.didExceedMaxLines) yield text;
  }
}

/// Words cut in two at the end of a line ("Notificatio-ns").
Iterable<String> _brokenWords() sync* {
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject;
    if (p is! RenderParagraph || !p.hasSize) continue;
    final text = p.text.toPlainText();
    // An address has no place to break; a timetable cell is as narrow as a day.
    if (text.contains('@') ||
        text.contains('/') ||
        find.ancestor(of: find.byWidget(e.widget), matching: find.byType(TimetablePage)).evaluate().isNotEmpty) {
      continue;
    }
    for (final m in RegExp('[A-Za-z]{4,}').allMatches(text)) {
      final boxes = p.getBoxesForSelection(TextSelection(baseOffset: m.start, extentOffset: m.end));
      if (boxes.map((b) => b.top.round()).toSet().length > 1) yield '${m[0]} in "${text.length > 40 ? text.substring(0, 40) : text}"';
    }
  }
}

void layoutMatrix(String lang, String role) {
  final data = jsonDecode(File('test/fixtures/layout/$lang-$role.json').readAsStringSync()) as Map<String, dynamic>;
  final recorded = Map<String, dynamic>.from(data['routes'] as Map);
  final now = DateTime.fromMillisecondsSinceEpoch(data['recorded_at'] as int);
  final snapshot = data['snapshot'] as Map<String, dynamic>?;
  setUpAll(loadLayoutFonts);

  for (final MapEntry(key: name, value: path) in (data['pages'] as Map<String, dynamic>).entries) {
    testWidgets('$lang $role/$name fits every width and text size', skip: _known.containsKey('$role/$name'), (tester) async {
      final api = await signedInApi({
        // One page of each list: asked for the next one, this would answer with the same page for ever.
        for (final e in recorded.entries)
          e.key: (_) async => json(
            e.value is Map ? {...e.value as Map, if ((e.value as Map).containsKey('next_cursor')) 'next_cursor': null} : e.value as Object,
          ),
        for (final k in recorded.keys)
          if (RegExp(r'^GET (/courses/[^/]+/live)$').firstMatch(k)?.group(1) case final live?)
            'POST $live/ticket': (_) async => json({
              'ticket': 't',
              'expires_in': 60,
              'protocols': ['unicou.v1', 'ticket.t'],
            }),
        // The recording has none: every page that tells about an AI tool's changes does.
        'GET /ai-changes': (_) async => json(aiChangesOfEveryKind(now.millisecondsSinceEpoch)),
      }, me: recorded['GET /me'] as Map<String, dynamic>);
      api.language = lang == 'en' ? LanguagePref.en : LanguagePref.zhTw;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);

      final found = <String>{};
      var at = '';
      final original = FlutterError.onError;
      FlutterError.onError = (d) => found.add('$at: ${_brief(d)}');
      try {
        await bootApp(
          tester,
          api,
          location: path as String,
          size: _sizes.first,
          extra: [clockProvider.overrideWithValue(() => now)],
          settle: false,
        );
        for (final c in api.live.connections) {
          if (!c.uri.path.contains('/courses/') || snapshot == null) continue;
          c
            ..open()
            ..push('snapshot', seq: 1, ts: now.millisecondsSinceEpoch, data: snapshot);
        }
        await pumpFrames(tester);
        Future<void> look(Size size, double scale, {bool half = false}) async {
          at = '${size.width.toInt()}×${size.height.toInt()}${half ? ' half open' : ''} @$scale';
          tester.view.physicalSize = size * tester.view.devicePixelRatio;
          final duo = size == duoClosed || size == duoOpen;
          tester.view.displayFeatures = [if (half) halfOpenFold(size, width: duo ? duoFoldWidth : 0)];
          final dpr = tester.view.devicePixelRatio;
          tester.view.padding = duo
              ? FakeViewPadding(right: duoPadding.right * dpr, bottom: duoPadding.bottom * dpr)
              : FakeViewPadding.zero;
          tester.view.viewPadding = tester.view.padding;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final backs = find.byType(UBackButton).hitTestable().evaluate().length;
          if (backs > 1) found.add('$at: $backs back buttons on one screen');
          if (scale == 1) {
            found.addAll([for (final l in _brokenLabels()) '$at: the label "$l" is broken over two lines']);
            found.addAll([for (final w in _brokenWords()) '$at: a word is cut in two: $w']);
          }
        }

        for (final size in _sizes) {
          for (final scale in _scales) {
            await look(size, scale);
          }
        }
        for (final (size, half) in _more) {
          for (final scale in [_scales.first, _scales.last]) {
            await look(size, scale, half: half);
          }
        }
        at = 'closing';
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 5));
      } finally {
        FlutterError.onError = original;
      }
      expect(found, isEmpty, reason: 'layout problems on $path:\n${found.join('\n')}\n');
    });
  }
}
