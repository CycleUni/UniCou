// google_sign_in_web loads Google's script as soon as it is registered; the web build must not include it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('google_sign_in resolves to the do-nothing web implementation', () {
    final plugins = jsonDecode(File('.flutter-plugins-dependencies').readAsStringSync()) as Map<String, dynamic>;
    final web = (plugins['plugins'] as Map<String, dynamic>)['web'] as List<dynamic>;
    final names = [for (final p in web) (p as Map<String, dynamic>)['name'] as String];
    expect(names, contains('google_sign_in_web_off'));
  });
}
