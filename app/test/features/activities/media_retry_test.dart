import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart' show ProgressCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/features/activities/media_viewer.dart';
import 'package:unicou_app/features/question_types/hotspot_view.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/uploads/upload_repository.dart';

/// Fails with [error] until it is null.
class _Repo implements UploadRepository {
  _Repo(this.error, {Uint8List? picture}) : picture = picture ?? _png;
  AppError? error;
  final Uint8List picture;
  int asked = 0;

  @override
  Future<Uint8List> download(String fileId, {ProgressCallback? onProgress}) async {
    asked++;
    if (error case final e?) throw e;
    return picture;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Bytes for a picture that is only looked for, never drawn: they do not decode.
final _png = Uint8List.fromList([
  ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0],
  ...[0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0, 1, 0, 0, 5, 0, 1, 0x0D, 0x0A, 0x2D, 0xB4],
  ...[0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82],
]);

/// 40 × 20, and it does decode.
Future<Uint8List> _realPng() async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 40, 20), ui.Paint()..color = const ui.Color(0xFF3366CC));
  final img = await rec.endRecording().toImage(40, 20);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<void> _pump(WidgetTester tester, _Repo repo, Widget child) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [uploadRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pump();
}

/// Longer than every automatic try takes.
Future<void> _outlast(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

const _reload = ValueKey('media-reload-f1');

void main() {
  testWidgets('a picture that did not load for the network is tried again by itself', (tester) async {
    final repo = _Repo(const AppError.network());
    await _pump(tester, repo, const MediaImage(fileId: 'f1'));
    expect(repo.asked, 1);
    expect(find.byKey(_reload), findsNothing, reason: 'still trying');
    repo.error = null;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(repo.asked, 2);
    expect(find.byType(Image), findsOneWidget);
    await _outlast(tester);
    expect(repo.asked, 2, reason: 'loaded: no more requests');
  });

  testWidgets('too many requests: not again before the server said', (tester) async {
    final repo = _Repo(const AppError(code: 'common.errThrottled', status: 429, retryAfter: Duration(seconds: 60)));
    await _pump(tester, repo, const MediaImage(fileId: 'f1'));
    repo.error = null;
    await tester.pump(const Duration(seconds: 59));
    expect(repo.asked, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(repo.asked, 2);
  });

  testWidgets('after a few tries it stops, and each tap asks once', (tester) async {
    final repo = _Repo(const AppError(code: 'common.errUnavailable', status: 503));
    await _pump(tester, repo, const MediaImage(fileId: 'f1'));
    await _outlast(tester);
    expect(repo.asked, 3);
    await tester.tap(find.byKey(_reload));
    await tester.pump();
    await tester.pump();
    expect(repo.asked, 4);
    repo.error = null;
    await tester.tap(find.byKey(_reload));
    await tester.pump();
    await tester.pump();
    expect(repo.asked, 5);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byKey(_reload), findsNothing);
  });

  testWidgets('a fault of the server is not repeated by itself, but a tap may try', (tester) async {
    final repo = _Repo(const AppError(code: 'common.errInternal', status: 500));
    await _pump(tester, repo, const MediaImage(fileId: 'f1'));
    await _outlast(tester);
    expect(repo.asked, 1);
    expect(find.byKey(_reload), findsOneWidget);
  });

  testWidgets('a picture that is not there or not mine is asked for once and offers nothing', (tester) async {
    for (final status in [403, 404]) {
      final repo = _Repo(AppError(code: 'upload.errNotAvailable', status: status));
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, repo, const MediaImage(fileId: 'f1'));
      await _outlast(tester);
      expect(repo.asked, 1);
      expect(find.byKey(_reload), findsNothing);
    }
  });

  testWidgets('a small option picture fits its reload button', (tester) async {
    await _pump(tester, _Repo(const AppError.network()), const MediaImage(fileId: 'f1', height: 40));
    await _outlast(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(_reload)).height, lessThanOrEqualTo(48));
  });

  testWidgets('a hotspot item can be answered after a reload', (tester) async {
    final repo = _Repo(const AppError.network());
    var taps = 0;
    await _pump(
      tester,
      repo,
      SizedBox(
        width: 300,
        height: 300,
        child: HotspotImage(fileId: 'f1', onTap: (_, _) => taps++),
      ),
    );
    await _outlast(tester);
    repo.error = null;
    await tester.tap(find.byKey(_reload));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_reload), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(taps, 0, reason: 'the reload is no answer');
  });

  testWidgets('a reloaded picture opens large; the reload itself opens nothing', (tester) async {
    final repo = _Repo(const AppError.network(), picture: await tester.runAsync(_realPng));
    await _pump(tester, repo, const MediaImage(fileId: 'f1'));
    await _outlast(tester);
    expect(find.byType(ZoomMark), findsNothing);
    repo.error = null;
    await tester.tap(find.byKey(_reload));
    await tester.pumpAndSettle();
    expect(find.byType(MediaViewer), findsNothing);
    // Decoded outside the test's clock, and without a size to tap until then.
    final picture = find.byType(Image);
    await tester.runAsync(() => precacheImage(tester.widget<Image>(picture).image, tester.element(picture)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('media-f1')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaViewer), findsOneWidget);
  });
}
