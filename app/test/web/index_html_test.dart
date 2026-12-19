import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web/index.html sets the mobile viewport before the engine starts', () {
    // Without it a phone lays the launch screen out at a desktop width until the engine adds its own tag.
    final html = File('web/index.html').readAsStringSync().replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final viewports = RegExp(r'<meta name="viewport" content="([^"]+)">').allMatches(html).map((m) => m[1]);
    // The engine's own content (full_page_embedding_strategy.dart), so nothing moves when it replaces the tag.
    expect(viewports, ['width=device-width, initial-scale=1.0, maximum-scale=5.0']);
    expect(html.indexOf('name="viewport"'), lessThan(html.indexOf('<style>')), reason: 'before the launch screen styles');
  });
}
