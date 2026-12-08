import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// `X-UniCou-App` (SDD §22.32.5): the App's platform and version on every request, Web included. The server only uses
/// it to ask for a newer App on exams that need one (426 `exam.errAppUpdateRequired`); it can be forged.
const appHeaderName = 'X-UniCou-App';

/// `web` / `ios` / `android` / `macos` / `windows` / `linux`.
String appPlatformName({bool isWeb = kIsWeb, TargetPlatform? platform}) {
  if (isWeb) return 'web';
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS => 'ios',
    TargetPlatform.android => 'android',
    TargetPlatform.macOS => 'macos',
    TargetPlatform.windows => 'windows',
    TargetPlatform.linux => 'linux',
    TargetPlatform.fuchsia => 'other',
  };
}

/// `<platform>/<semver>+<build>`, e.g. `ios/0.1.0+1` (no `+<build>` when there is none).
String appHeaderValue({required String platform, required String version, String buildNumber = ''}) =>
    '$platform/$version${buildNumber.isEmpty ? '' : '+$buildNumber'}';

/// The semver part of an `X-UniCou-App` value, as the server reads it (null when malformed).
List<int>? appHeaderSemver(String header) {
  final m = RegExp(r'^[a-z]+/(\d+)\.(\d+)\.(\d+)(?:[+-][0-9A-Za-z.+-]*)?$').firstMatch(header.trim());
  return m == null ? null : [int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)];
}

/// The pubspec version, used when the package info cannot be read.
const appVersionFallback = '0.1.0';

/// Before `runApp`: the header from the package info; a failure (tests, an odd platform) sends the pubspec default.
Future<String> loadAppHeader() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = info.version.isEmpty ? appVersionFallback : info.version;
    return appHeaderValue(platform: appPlatformName(), version: version, buildNumber: info.buildNumber);
  } on Object {
    return appHeaderValue(platform: appPlatformName(), version: appVersionFallback);
  }
}

/// Overridden in main() with [loadAppHeader].
final appHeaderProvider = Provider<String>((ref) => appHeaderValue(platform: appPlatformName(), version: appVersionFallback));
