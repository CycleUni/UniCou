import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

/// Callers that need idempotency pass `Options(extra: {idempotencyKey: key})`, generated once and reused
/// across retries (SDD §16.8), so a resend never creates a second answer or check-in.
const idempotencyKey = 'idempotencyKey';

class IdempotencyInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final key = options.extra[idempotencyKey];
    if (key is String) options.headers['Idempotency-Key'] = key;
    handler.next(options);
  }
}

/// The key one create form holds for its whole lifetime (D30): generated when the form opens, sent on every
/// submit of that form, and rotated only after a submit succeeds. A manual retry after an ambiguous failure
/// (the server created the row but the answer never arrived) therefore replays the same key and returns the
/// first row instead of creating a second one; the next, genuinely new create gets a fresh key.
class CreateKey {
  String _value = const Uuid().v7();

  /// The key to send with the form's next submit.
  String get value => _value;

  /// Call only after a submit succeeds: the following create is a new one and needs a new key.
  void rotate() => _value = const Uuid().v7();
}

/// Options for a REST create (course, announcement, question, assignment, discussion, reply, message, attendance):
/// [key] is the form's [CreateKey.value], reused across its retries. Without one (a caller with no form to hold
/// a key) a fresh key still covers a replay of that same request, after a token refresh say.
Options idempotentCreateOptions([String? key]) => Options(extra: {idempotencyKey: key ?? const Uuid().v7()});
