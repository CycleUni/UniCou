import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/errors/app_error.dart';
import 'file_source.dart';
import 'upload_policy.dart';
import 'upload_repository.dart';

enum UploadPhase { idle, preparing, uploading, done, failed, cancelled }

enum RejectReason { empty, tooLarge, typeNotAllowed }

/// A file the app refuses before uploading (front-end policy check, SDD §13.2).
class UploadRejected implements Exception {
  const UploadRejected(this.reason, {this.maxBytes});
  final RejectReason reason;
  final int? maxBytes;

  @override
  String toString() => 'UploadRejected($reason)';
}

/// One file through the two-step upload (SDD §13.1): check → `POST /uploads` → `PUT` the bytes with
/// progress. A failed PUT is retried with the same ticket while it is valid (the row stays `pending`),
/// otherwise with a new one; cancelling leaves the pending row for the cleanup cron.
class UploadController extends ChangeNotifier {
  UploadController({
    required UploadRepository repository,
    required this.policy,
    required this.purpose,
    this.courseId,
    DateTime Function()? clock,
  }) : _repo = repository,
       _clock = clock ?? DateTime.now;

  final UploadRepository _repo;
  final UploadPolicy policy;
  final UploadPurpose purpose;

  /// Null for a file that belongs to no course.
  final String? courseId;
  final DateTime Function() _clock;

  UploadPhase phase = UploadPhase.idle;
  PickedFile? file;
  String? contentType;
  int sent = 0;
  Object? error;

  /// Set once the server committed the file.
  String? fileId;

  UploadTicket? _ticket;
  CancelToken? _cancel;
  int _generation = 0;
  bool _disposed = false;

  bool get busy => phase == UploadPhase.preparing || phase == UploadPhase.uploading;
  bool get canRetry => file != null && (phase == UploadPhase.failed || phase == UploadPhase.cancelled) && error is! UploadRejected;

  /// 0…1 while uploading; null before the first byte is counted.
  double? get progress {
    final size = file?.size ?? 0;
    if (size <= 0 || phase != UploadPhase.uploading) return phase == UploadPhase.done ? 1 : null;
    return math.min(1, sent / size);
  }

  void _set(VoidCallback f) {
    f();
    if (!_disposed) notifyListeners();
  }

  /// Front-end checks: not empty, type allowed (images sniffed by magic bytes, like the backend), size
  /// within the purpose's limit. Returns the content type to declare.
  Future<String> check(PickedFile f) async {
    if (f.size <= 0) throw const UploadRejected(RejectReason.empty);
    final types = policy.typesFor(purpose);
    String ct;
    if (types == null) {
      ct = contentTypeFromName(f.name);
    } else {
      final head = BytesBuilder(copy: false);
      await for (final chunk in f.file.openRead(0, math.min(sniffBytes, f.size))) {
        head.add(chunk);
      }
      final sniffed = sniff(head.takeBytes());
      if (sniffed == null || !types.contains(sniffed)) throw const UploadRejected(RejectReason.typeNotAllowed);
      ct = sniffed;
    }
    final max = policy.maxBytesFor(purpose, ct);
    if (f.size > max) throw UploadRejected(RejectReason.tooLarge, maxBytes: max);
    return ct;
  }

  /// Uploads [f]; resolves to the committed file id, or null on failure / cancel (see [error]).
  Future<String?> start(PickedFile f) {
    _cancel?.cancel();
    _set(() {
      file = f;
      contentType = null;
      fileId = null;
      _ticket = null;
      sent = 0;
      error = null;
      phase = UploadPhase.preparing;
    });
    return _run();
  }

  /// Tries the same file again.
  Future<String?> retry() {
    if (!canRetry) return Future.value(fileId);
    _set(() {
      error = null;
      sent = 0;
      phase = UploadPhase.preparing;
    });
    return _run();
  }

  void cancel() {
    if (!busy) return;
    _generation++;
    _cancel?.cancel();
    _set(() {
      phase = UploadPhase.cancelled;
      sent = 0;
    });
  }

  /// Back to "nothing picked".
  void reset() {
    cancel();
    _set(() {
      phase = UploadPhase.idle;
      file = null;
      fileId = null;
      error = null;
      _ticket = null;
    });
  }

  Future<String?> _run() async {
    final gen = ++_generation;
    final f = file!;
    final cancel = _cancel = CancelToken();
    try {
      final ct = contentType ??= await check(f);
      if (gen != _generation) return null;
      final reuse = _ticket != null && _ticket!.expiresAt.isAfter(_clock().add(const Duration(minutes: 1)));
      final t = reuse
          ? _ticket!
          : _ticket = await _repo.ticket(purpose: purpose, courseId: courseId, contentType: ct, size: f.size, name: f.name);
      if (gen != _generation) return null;
      _set(() => phase = UploadPhase.uploading);
      try {
        await _repo.put(
          t,
          body: _chunked(f.file.openRead()),
          size: f.size,
          contentType: ct,
          cancel: cancel,
          onProgress: (s, _) {
            if (gen == _generation) _set(() => sent = s);
          },
        );
      } on AppError catch (e) {
        // A replayed PUT whose first attempt did commit (the answer was lost) — the file is there.
        if (!(reuse && e.code == 'upload.errAlreadyUploaded')) {
          // An expired / mismatched token: the next retry asks for a new ticket.
          if (e.code == 'upload.errTokenInvalid' || e.code == 'upload.errAlreadyUploaded') _ticket = null;
          rethrow;
        }
      }
      if (gen != _generation) return null;
      _set(() {
        fileId = t.fileId;
        phase = UploadPhase.done;
      });
      return t.fileId;
    } on Object catch (e) {
      if (gen != _generation || cancel.isCancelled) return null;
      _set(() {
        error = e;
        phase = UploadPhase.failed;
      });
      return null;
    }
  }

  /// In-memory files arrive as one chunk; split them so send progress moves smoothly.
  static Stream<List<int>> _chunked(Stream<List<int>> s) async* {
    const size = 64 * 1024;
    await for (final c in s) {
      for (var i = 0; i < c.length; i += size) {
        yield c is Uint8List ? Uint8List.sublistView(c, i, math.min(i + size, c.length)) : c.sublist(i, math.min(i + size, c.length));
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancel?.cancel();
    super.dispose();
  }
}
