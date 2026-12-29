import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/env.dart';
import '../platform/capabilities.dart';
import 'os_version_stub.dart' if (dart.library.io) 'os_version_io.dart' as os;

/// What the App Store says about the newest version of this app.
class StoreListing {
  const StoreListing({required this.version, this.minimumOsVersion});

  final String version;
  final String? minimumOsVersion;
}

/// The App Store's side of an update notice (SDD §22.79): Apple has no in-app update API, only a public lookup.
/// Behind an interface so tests use a fake.
abstract class StoreUpdates {
  /// Null when the store cannot be asked or its answer is not the expected one.
  Future<StoreListing?> lookup();

  /// This device's OS version, as the OS describes it; null when unknown.
  String? get osVersion;
}

/// A plain request to Apple with the app id and nothing else: not the App's `ApiClient`, so no credentials and no App
/// headers. Every failure reads as "nothing".
class AppStoreLookup implements StoreUpdates {
  AppStoreLookup(this.id, {this.adapter, this.timeout = const Duration(seconds: 5)});

  /// The number at the end of the App Store address.
  final String id;
  final HttpClientAdapter? adapter;
  final Duration timeout;

  static const _bundleId = 'com.cycleuni.unicou';

  @override
  String? get osVersion => os.osVersion();

  @override
  Future<StoreListing?> lookup() async {
    final dio = Dio(BaseOptions(connectTimeout: timeout, receiveTimeout: timeout));
    if (adapter case final a?) dio.httpClientAdapter = a;
    try {
      // Plain: Apple labels its JSON `text/javascript`.
      final response = await dio
          .getUri<String>(
            Uri.https('itunes.apple.com', '/lookup', {'id': id, 'country': 'tw'}),
            options: Options(responseType: ResponseType.plain),
          )
          .timeout(timeout);
      final body = jsonDecode(response.data!) as Map<String, dynamic>;
      final app = (body['results'] as List).first as Map<String, dynamic>;
      if (app['bundleId'] != _bundleId) return null;
      return StoreListing(version: app['version'] as String, minimumOsVersion: app['minimumOsVersion'] as String?);
    } on Object {
      return null;
    } finally {
      dio.close(force: true);
    }
  }
}

/// [Env.appStoreUrl], replaceable in tests.
final appStoreUrlProvider = Provider<String>((ref) => Env.appStoreUrl);

/// Null where there is no App Store to ask: not iOS, the demo, or no app id configured.
final storeUpdatesProvider = Provider<StoreUpdates?>((ref) {
  if (Env.demo || !ref.watch(platformCapabilitiesProvider).isIos) return null;
  final id = RegExp(r'/id(\d+)(?:[/?#]|$)').firstMatch(ref.watch(appStoreUrlProvider))?[1];
  return id == null ? null : AppStoreLookup(id);
});
