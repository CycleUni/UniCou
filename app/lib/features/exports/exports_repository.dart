import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart' as idem;
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';
import 'export_models.dart';

class ExportsRepository {
  ExportsRepository(this._api);
  final ApiClient _api;

  /// `202` with the queued job (T-GRD-05/06). [idempotencyKey] is reused if the user retries the same request.
  Future<ExportJob> create(String cid, {required String kind, required String format, required String idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/exports',
      data: {'kind': kind, 'format': format},
      options: Options(extra: {idem.idempotencyKey: idempotencyKey}),
    );
    return ExportJob.fromJson(res.data!);
  });

  /// Download history, newest first.
  Future<Page<ExportJob>> list(String cid, {String? cursor}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/exports', queryParameters: {'limit': 20, 'cursor': ?cursor});
    return Page.fromJson(res.data!, ExportJob.fromJson);
  });

  /// The file bytes; `export.errExpired` / `export.errNotReady` when it can't be served.
  Future<Uint8List> download(String eid) => apiCall(() async {
    final res = await _api.dio.get<List<int>>('/exports/$eid/download', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data ?? const []);
  });
}

final exportsRepositoryProvider = Provider<ExportsRepository>((ref) => ExportsRepository(ref.watch(apiClientProvider)));
