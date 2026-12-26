import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/error.dart';
import '../../core/network/providers.dart';
import 'upload_policy.dart';

/// `POST /uploads` answer: where and with which token to PUT the bytes.
class UploadTicket {
  const UploadTicket({required this.fileId, required this.uploadUrl, required this.token, required this.expiresAt});

  factory UploadTicket.fromJson(Map<String, dynamic> j, DateTime now) => UploadTicket(
    fileId: j['file_id'] as String,
    uploadUrl: j['upload_url'] as String,
    token: j['upload_token'] as String,
    expiresAt: now.add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 900)),
  );

  final String fileId;

  /// `/api/v1/uploads/{fid}` (origin-relative).
  final String uploadUrl;
  final String token;
  final DateTime expiresAt;
}

/// Signed addresses of pictures by file id, and how long they work.
class SignedUrls {
  const SignedUrls({this.urls = const {}, this.life = Duration.zero});

  factory SignedUrls.fromJson(Object? j) => j is! Map
      ? const SignedUrls()
      : SignedUrls(
          urls: {for (final e in ((j['urls'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
          life: Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 0),
        );

  final Map<String, String> urls;
  final Duration life;
}

/// Two-step uploads and download tokens (C-SYS-04; SDD §13).
class UploadRepository {
  UploadRepository(this._api)
    : _bytes = Dio(
        BaseOptions(
          baseUrl: _api.dio.options.baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 60),
          responseType: ResponseType.json,
        ),
      ) {
    // The PUT is authorised by the upload token alone: no session header, no refresh, no cookies. Downloads
    // add the session credential per request (see [fetchUrl]).
    _bytes.httpClientAdapter = _api.dio.httpClientAdapter;
    _bytes.interceptors.addAll([ErrorInterceptor()]);
  }

  final ApiClient _api;
  final Dio _bytes;

  /// `/api/v1/x` (what the backend hands out) → a path under the client's `/api/v1` base, or an absolute
  /// URL when the backend points elsewhere.
  String _local(String url) {
    final base = Uri.parse(_api.dio.options.baseUrl);
    if (url.startsWith(base.path) && base.path.isNotEmpty) return url.substring(base.path.length);
    return base.resolve(url).toString();
  }

  Future<UploadTicket> ticket({
    required UploadPurpose purpose,
    String? courseId,
    required String contentType,
    required int size,
    required String name,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/uploads',
      data: {
        'purpose': purpose.wire,
        'course_id': ?courseId,
        'content_type': contentType,
        'size': size,
        'name': name.length > 200 ? name.substring(0, 200) : name,
      },
    );
    return UploadTicket.fromJson(res.data!, DateTime.now());
  });

  /// Streams [body] (exactly [size] bytes) to the upload URL. The backend checks length, type and magic
  /// bytes, writes once and commits; a replay answers 409 `upload.errAlreadyUploaded`.
  Future<void> put(
    UploadTicket t, {
    required Stream<List<int>> body,
    required int size,
    required String contentType,
    ProgressCallback? onProgress,
    CancelToken? cancel,
  }) => apiCall(() async {
    await _bytes.put<Object?>(
      _local(t.uploadUrl),
      data: body,
      cancelToken: cancel,
      onSendProgress: onProgress,
      options: Options(contentType: contentType, headers: {'Authorization': 'Upload ${t.token}', Headers.contentLengthHeader: size}),
    );
  });

  /// A 5-minute `GET /files/{fid}?t=` URL (origin-relative path as the backend returns it).
  Future<String> downloadUrl(String fileId) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/uploads/$fileId/download-url');
    return res.data!['url'] as String;
  });

  /// Like [downloadUrl], for a picture of somebody's question set behind its share link (SDD §22.95). The token goes
  /// in the body, so no address holds it.
  Future<SignedUrls> sharedPictureUrl(String token, String fileId) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/shared-question-sets/picture', data: {'token': token, 'file_id': fileId});
    return SignedUrls.fromJson({
      ...res.data!,
      'urls': {fileId: res.data!['url']},
    });
  });

  /// The file's bytes, through a fresh download token.
  Future<Uint8List> download(String fileId, {ProgressCallback? onProgress}) async =>
      fetchUrl(await downloadUrl(fileId), onProgress: onProgress);

  /// Bytes behind a signed `/api/v1/files/{fid}?t=…` URL the backend already handed out (e.g. `file_url`).
  ///
  /// The request carries the same session credential as any API call (native / bearer web: `Authorization:
  /// Bearer`; cookie web: the browser's cookies, `withCredentials`), so the backend can check the URL was issued
  /// to this user. The token never goes into the URL. An expired access token is simply ignored by the backend
  /// (the signed URL still decides), so this does not refresh.
  Future<Uint8List> fetchUrl(String url, {ProgressCallback? onProgress}) async {
    return apiCall(() async {
      final target = _local(url);
      // Only to the API's own origin: a signed URL that points at another host (a CDN, say) never sees the token.
      final base = Uri.parse(_api.dio.options.baseUrl);
      final here = base.resolve(target);
      final sameOrigin = here.scheme == base.scheme && here.host == base.host && here.port == base.port;
      final token = sameOrigin ? _api.store.accessToken : null;
      final res = await _bytes.get<List<int>>(
        target,
        onReceiveProgress: onProgress,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Authorization': ?(token == null ? null : 'Bearer $token')},
          extra: {'withCredentials': sameOrigin},
        ),
      );
      return Uint8List.fromList(res.data ?? const []);
    });
  }
}

final uploadRepositoryProvider = Provider<UploadRepository>((ref) => UploadRepository(ref.watch(apiClientProvider)));
