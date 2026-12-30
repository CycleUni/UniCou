import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'api_client.dart';

/// A spreadsheet template under the site's `/templates/` (Static Assets, so no Worker run; site/templates/README.md),
/// or null where it is not served (an older deploy, a dev server without assets): the caller then asks the API route,
/// which answers the same content.
Future<Uint8List?> staticTemplate(ApiClient api, String name) async {
  final origin = api.dio.options.baseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '');
  try {
    // The API client's transport without its headers.
    final plain = Dio()..httpClientAdapter = api.dio.httpClientAdapter;
    final res = await plain.get<List<int>>('$origin/templates/$name', options: Options(responseType: ResponseType.bytes));
    final b = res.data;
    if (b == null || b.isEmpty) return null;
    // A single-page-app fallback answers 200 with index.html for a missing file: xlsx is a zip (`PK`), csv no HTML page.
    final real = name.endsWith('.xlsx') ? b.length > 2 && b[0] == 0x50 && b[1] == 0x4b : b[0] != 0x3c;
    return real ? Uint8List.fromList(b) : null;
  } on DioException {
    return null;
  }
}
