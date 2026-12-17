import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';
import 'package:unicou_app/shared/uploads/upload_controller.dart';
import 'package:unicou_app/shared/uploads/upload_policy.dart';
import 'package:unicou_app/shared/uploads/upload_repository.dart';
import 'package:unicou_app/shared/uploads/upload_tile.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/pump.dart';

void main() {
  late Completer<FakeResponse> put;
  late int puts;

  UploadController controller({UploadPolicy policy = const UploadPolicy()}) {
    puts = 0;
    put = Completer();
    final adapter = FakeAdapter((o) async {
      if (o.method == 'POST') {
        return const FakeResponse(201, {'file_id': 'f1', 'upload_url': '/api/v1/uploads/f1', 'upload_token': 't', 'expires_in': 900});
      }
      puts++;
      return put.future;
    });
    final c = UploadController(
      repository: UploadRepository(ApiClient(baseUrl: 'http://api.test/api/v1', store: MemoryTokenStore(), adapter: adapter)),
      policy: policy,
      purpose: UploadPurpose.assignmentSubmission,
      courseId: 'c1',
    );
    addTearDown(c.dispose);
    return c;
  }

  PickedFile file(int n) => PickedFile(
    file: XFile.fromData(Uint8List(n), name: 'hw.pdf'),
    name: 'hw.pdf',
    size: n,
  );

  testWidgets('uploading: progress and cancel; cancelled: retry', (tester) async {
    final c = controller();
    await pumpApp(tester, Scaffold(body: UploadTile(controller: c)), settle: false);
    await tester.runAsync(() async => unawaited(c.start(file(2048))));
    // The upload runs on real time: wait (up to 4 s) for the tile to show it instead of a fixed pause a slow runner can miss.
    for (var i = 0; i < 80 && find.textContaining('上傳中').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(find.text('hw.pdf'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-progress')), findsOneWidget);
    expect(find.textContaining('上傳中'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('upload-cancel')));
    await tester.pump();
    expect(find.text('2 KB · 已取消上傳'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-progress')), findsNothing);
  });

  testWidgets('a rejected file shows why and offers no retry', (tester) async {
    final c = controller(policy: const UploadPolicy(homeworkMaxBytes: 1024));
    await pumpApp(tester, Scaffold(body: UploadTile(controller: c)), settle: false);
    await tester.runAsync(() => c.start(file(4096)));
    await tester.pump();
    expect(find.text('4 KB · 檔案太大，單檔上限 1 KB'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-retry')), findsNothing);
    expect(puts, 0);
  });

  testWidgets('a server failure shows the translated code; retry succeeds', (tester) async {
    final c = controller();
    await pumpApp(tester, Scaffold(body: UploadTile(controller: c)), settle: false);
    put.complete(FakeResponse.error(400, 'upload.errContentMismatch'));
    await tester.runAsync(() => c.start(file(10)));
    await tester.pump();
    expect(find.text('10 B · 檔案內容與格式不符'), findsOneWidget);
    put = Completer()..complete(const FakeResponse(201, {}));
    expect(find.byKey(const ValueKey('upload-retry')), findsOneWidget);
    await tester.runAsync(c.retry);
    await tester.pump();
    expect(find.text('10 B · 上傳完成'), findsOneWidget);
    expect(c.fileId, 'f1');
  });
}
