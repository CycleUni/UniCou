import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';
import 'package:unicou_app/shared/uploads/upload_controller.dart';
import 'package:unicou_app/shared/uploads/upload_policy.dart';
import 'package:unicou_app/shared/uploads/upload_repository.dart';

import '../../helpers/fake_adapter.dart';

/// Like FakeAdapter, but drains the request body (so dio reports send progress) and can hold a request.
class StreamingAdapter implements HttpClientAdapter {
  StreamingAdapter(this.handler);
  final Future<FakeResponse> Function(RequestOptions o, Uint8List body) handler;
  final List<RequestOptions> requests = [];
  final List<Uint8List> bodies = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final b = BytesBuilder();
    if (requestStream != null) {
      await for (final c in requestStream) {
        b.add(c);
      }
    }
    final body = b.takeBytes();
    bodies.add(body);
    final r = await handler(options, body);
    return ResponseBody.fromString(
      r.body == null ? '' : jsonEncode(r.body),
      r.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Uint8List jpegBytes(int n) => Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, for (var i = 4; i < n; i++) i % 256]);

Future<PickedFile> picked(Uint8List bytes, String name) => PickedFile.of(XFile.fromData(bytes, name: name), name: name);

FakeResponse ticketJson(String fid, {int expiresIn = 900}) => FakeResponse(201, {
  'file_id': fid,
  'upload_url': '/api/v1/uploads/$fid',
  'upload_token': 'tok-$fid',
  'expires_in': expiresIn,
  'max_bytes': 1,
});

Future<(UploadController, StreamingAdapter)> setUp0(
  Future<FakeResponse> Function(RequestOptions o, Uint8List body) handler, {
  UploadPurpose purpose = UploadPurpose.assignmentSubmission,
  UploadPolicy policy = const UploadPolicy(),
}) async {
  final adapter = StreamingAdapter(handler);
  final store = MemoryTokenStore();
  await store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  final api = ApiClient(baseUrl: 'http://api.test/api/v1', store: store, adapter: adapter);
  final c = UploadController(repository: UploadRepository(api), policy: policy, purpose: purpose, courseId: 'c1');
  addTearDown(c.dispose);
  return (c, adapter);
}

void main() {
  group('policy helpers', () {
    test('sniff matches the backend magic bytes', () {
      expect(sniff(jpegBytes(16)), 'image/jpeg');
      expect(sniff(Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0])), 'image/png');
      expect(sniff(Uint8List.fromList(ascii.encode('RIFF\x00\x00\x00\x00WEBPVP8 '))), 'image/webp');
      expect(sniff(Uint8List.fromList(ascii.encode('\x00\x00\x00\x18ftypheic\x00\x00'))), 'image/heic');
      expect(sniff(Uint8List.fromList(ascii.encode('%PDF-1.7\n'))), 'application/pdf');
      expect(sniff(Uint8List.fromList(ascii.encode('hello world!!!!!'))), isNull);
      expect(sniff(Uint8List(0)), isNull);
    });

    test('limits come from GET /config policy', () {
      final p = UploadPolicy.of(
        AppConfig.fromJson({
          'policy': {
            'IMAGE_TYPES': ['image/jpeg', 'image/png'],
            'IMAGE_MAX_BYTES': 5,
            'HOMEWORK_MAX_BYTES': 50,
          },
        }),
      );
      expect(p.typesFor(UploadPurpose.itemMedia), ['image/jpeg', 'image/png']);
      expect(p.maxBytesFor(UploadPurpose.answerImage, 'image/png'), 5);
      expect(p.maxBytesFor(UploadPurpose.assignmentSubmission, 'a/b'), 50);
      expect(UploadPolicy.of(AppConfig.fromJson(const {})).homeworkMaxBytes, 100 * 1024 * 1024);
    });

    test('content type from the name; unknown is octet-stream', () {
      expect(contentTypeFromName('report.PDF'), 'application/pdf');
      expect(contentTypeFromName('a.docx'), 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
      expect(contentTypeFromName('code.xyz'), 'application/octet-stream');
      expect(contentTypeFromName('noext'), 'application/octet-stream');
    });

    test('limits per purpose (SDD §13.2)', () {
      const p = UploadPolicy();
      expect(p.typesFor(UploadPurpose.assignmentSubmission), isNull);
      expect(p.typesFor(UploadPurpose.answerImage), isNot(contains('application/pdf')));
      expect(p.typesFor(UploadPurpose.announcement), contains('application/pdf'));
      expect(p.maxBytesFor(UploadPurpose.assignmentBrief, 'x/y'), 100 * 1024 * 1024);
      expect(p.maxBytesFor(UploadPurpose.explanation, 'application/pdf'), 20 * 1024 * 1024);
      expect(p.maxBytesFor(UploadPurpose.itemMedia, 'image/png'), 10 * 1024 * 1024);
      expect(formatBytes(100 * 1024 * 1024), '100 MB');
      expect(formatBytes(1536 * 1024), '1.5 MB');
      expect(formatBytes(2048), '2 KB');
    });
  });

  group('front-end checks', () {
    test('too large, wrong type and empty files never reach the server', () async {
      final (c, a) = await setUp0(
        (o, b) async => ticketJson('f1'),
        purpose: UploadPurpose.answerImage,
        policy: const UploadPolicy(imageMaxBytes: 100),
      );
      await c.start(await picked(jpegBytes(101), 'big.jpg'));
      expect(c.phase, UploadPhase.failed);
      expect((c.error! as UploadRejected).reason, RejectReason.tooLarge);
      expect((c.error! as UploadRejected).maxBytes, 100);
      expect(c.canRetry, isFalse);

      // Named .jpg, but the bytes are text: sniffed like the backend would.
      await c.start(await picked(Uint8List.fromList(utf8.encode('not really an image')), 'fake.jpg'));
      expect((c.error! as UploadRejected).reason, RejectReason.typeNotAllowed);

      await c.start(await picked(Uint8List(0), 'empty.png'));
      expect((c.error! as UploadRejected).reason, RejectReason.empty);
      expect(a.requests, isEmpty);
    });

    test('images are declared by their bytes (a HEIC renamed .jpg is sent as heic)', () async {
      final (c, a) = await setUp0(
        (o, b) async => o.method == 'POST' ? ticketJson('f1') : const FakeResponse(201, {'file_id': 'f1'}),
        purpose: UploadPurpose.answerImage,
      );
      final heic = Uint8List.fromList([...ascii.encode('\x00\x00\x00\x18ftypheic'), ...List.filled(40, 1)]);
      expect(await c.start(await picked(heic, 'photo.jpg')), 'f1');
      expect((a.requests.first.data as Map)['content_type'], 'image/heic');
      expect(a.requests.last.headers[Headers.contentTypeHeader], 'image/heic');
    });
  });

  test('two-step upload: ticket, then PUT of the raw bytes with the upload token and progress', () async {
    final bytes = Uint8List.fromList(List.generate(300 * 1024, (i) => i % 251));
    final (c, a) = await setUp0(
      (o, b) async => o.method == 'POST' ? ticketJson('f1') : const FakeResponse(201, {'file_id': 'f1', 'size': 1}),
    );
    final progress = <double?>[];
    c.addListener(() => progress.add(c.progress));
    final f = await picked(bytes, '期末報告.docx');
    expect(await c.start(f), 'f1');
    expect(c.phase, UploadPhase.done);
    expect(c.fileId, 'f1');

    final post = a.requests[0];
    expect('${post.method} ${post.path}', 'POST /uploads');
    expect(post.data, {
      'purpose': 'assignment_submission',
      'course_id': 'c1',
      'content_type': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'size': bytes.length,
      'name': '期末報告.docx',
    });
    final put = a.requests[1];
    expect('${put.method} ${put.uri}', 'PUT http://api.test/api/v1/uploads/f1');
    expect(put.headers['Authorization'], 'Upload tok-f1'); // not the session's Bearer
    expect(put.headers[Headers.contentLengthHeader], bytes.length);
    expect(put.headers[Headers.contentTypeHeader], 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    expect(a.bodies[1], bytes);
    expect(progress.whereType<double>().where((p) => p > 0 && p < 1), isNotEmpty);
    expect(c.progress, 1);
  });

  test('a failed PUT is retried with the same ticket and without picking again', () async {
    var puts = 0;
    final (c, a) = await setUp0((o, b) async {
      if (o.method == 'POST') return ticketJson('f1');
      return ++puts == 1 ? FakeResponse.error(503, 'common.errUnavailable') : const FakeResponse(201, {'file_id': 'f1'});
    });
    expect(await c.start(await picked(jpegBytes(64), 'a.bin')), isNull);
    expect(c.phase, UploadPhase.failed);
    expect((c.error! as AppError).code, 'common.errUnavailable');
    expect(c.canRetry, isTrue);
    expect(await c.retry(), 'f1');
    expect(a.requests.where((r) => r.method == 'POST'), hasLength(1));
    expect(a.bodies.last, hasLength(64));
  });

  test('a replayed PUT that had committed counts as done; an invalid token asks for a new ticket', () async {
    var puts = 0;
    var tickets = 0;
    final (c, a) = await setUp0((o, b) async {
      if (o.method == 'POST') return ticketJson('f${++tickets}');
      puts++;
      return switch (puts) {
        1 => FakeResponse.error(502, 'common.errUnavailable'),
        2 => FakeResponse.error(409, 'upload.errAlreadyUploaded'),
        3 => FakeResponse.error(401, 'upload.errTokenInvalid'),
        _ => const FakeResponse(201, {}),
      };
    });
    await c.start(await picked(jpegBytes(32), 'a.zip'));
    expect(await c.retry(), 'f1');
    expect(c.phase, UploadPhase.done);

    await c.start(await picked(jpegBytes(32), 'b.zip')); // ticket f2, PUT 3: token invalid
    expect((c.error! as AppError).code, 'upload.errTokenInvalid');
    expect(await c.retry(), 'f3');
    expect(tickets, 3);
  });

  test('an expired ticket is not reused', () async {
    var puts = 0;
    var tickets = 0;
    final (c, a) = await setUp0((o, b) async {
      // Valid for 30 s: less than the minute of slack a retry needs.
      if (o.method == 'POST') return ticketJson('f${++tickets}', expiresIn: 30);
      return ++puts == 1 ? FakeResponse.error(500, 'common.errInternal') : const FakeResponse(201, {});
    });
    await c.start(await picked(jpegBytes(32), 'a.zip'));
    await c.retry();
    expect(a.requests.where((r) => r.method == 'POST'), hasLength(2));
  });

  test('cancel stops the PUT; the same file can be sent again', () async {
    final gate = Completer<void>();
    var puts = 0;
    final (c, a) = await setUp0((o, b) async {
      if (o.method == 'POST') return ticketJson('f1');
      if (++puts == 1) await gate.future;
      return const FakeResponse(201, {});
    });
    final run = c.start(await picked(jpegBytes(32), 'a.zip'));
    await pumpEventQueue();
    expect(c.phase, UploadPhase.uploading);
    expect(c.busy, isTrue);
    c.cancel();
    expect(await run, isNull);
    expect(c.phase, UploadPhase.cancelled);
    expect(c.error, isNull);
    gate.complete();
    expect(await c.retry(), 'f1');
  });

  test('download: a fresh download token, then the bytes with the session credential beside the signed URL', () async {
    final adapter = FakeAdapter(
      (o) async => o.path == '/uploads/f9/download-url'
          ? const FakeResponse(200, {'url': '/api/v1/files/f9?t=dl', 'expires_in': 300})
          : const FakeResponse(200, null, {}, [1, 2, 3]),
    );
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
    final repo = UploadRepository(ApiClient(baseUrl: 'http://api.test/api/v1', store: store, adapter: adapter));
    expect(await repo.download('f9'), [1, 2, 3]);
    final get = adapter.requests.last;
    expect('${get.method} ${get.uri}', 'GET http://api.test/api/v1/files/f9?t=dl');
    expect(get.headers['Authorization'], 'Bearer at');
    expect(get.uri.queryParameters.keys, ['t']); // the credential is never in the URL
    expect(get.extra['withCredentials'], isTrue);
  });

  test('download: cookie web sends no Authorization header (the cookie authenticates); signed URL fetches still work', () async {
    final adapter = FakeAdapter((o) async => const FakeResponse(200, null, {}, [7]));
    final repo = UploadRepository(ApiClient(baseUrl: 'http://api.test/api/v1', store: MemoryTokenStore(), adapter: adapter));
    expect(await repo.fetchUrl('/api/v1/files/f9?t=dl'), [7]);
    expect(adapter.requests.single.headers.containsKey('Authorization'), isFalse);
    expect(adapter.requests.single.extra['withCredentials'], isTrue);
  });

  test('download: a signed URL on another host never receives the token or cookies', () async {
    final adapter = FakeAdapter((o) async => const FakeResponse(200, null, {}, [9]));
    final store = MemoryTokenStore();
    await store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
    final repo = UploadRepository(ApiClient(baseUrl: 'http://api.test/api/v1', store: store, adapter: adapter));
    expect(await repo.fetchUrl('https://cdn.other.test/files/f9?t=dl'), [9]);
    final get = adapter.requests.single;
    expect(get.uri.host, 'cdn.other.test');
    expect(get.headers.containsKey('Authorization'), isFalse);
    expect(get.extra['withCredentials'], isFalse);
  });

  test('the upload PUT still uses the upload token, never the session', () async {
    final (c, a) = await setUp0((o, b) async => o.method == 'POST' ? ticketJson('f1') : const FakeResponse(201, {}));
    await c.start(await picked(jpegBytes(32), 'a.zip'));
    expect(a.requests.firstWhere((r) => r.method == 'PUT').headers['Authorization'], startsWith('Upload '));
  });
}
