import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/network/api_base.dart';

void main() {
  final page = Uri.parse('https://unicou-app.acct.workers.dev/courses/x');

  test('API_BASE + /api/v1; empty API_BASE means same origin (D phase)', () {
    expect(apiBaseUrl('https://unicou-api.acct.workers.dev', page), 'https://unicou-api.acct.workers.dev/api/v1');
    expect(apiBaseUrl('https://unicou-api.acct.workers.dev/', page), 'https://unicou-api.acct.workers.dev/api/v1');
    expect(apiBaseUrl('', Uri.parse('https://unicou.example/app/courses/x')), 'https://unicou.example/api/v1');
  });

  test('live socket URI swaps the scheme and always lives under /api/v1', () {
    expect(liveSocketUri('https://api.example', page, 'c1').toString(), 'wss://api.example/api/v1/courses/c1/live/ws');
    expect(liveSocketUri('http://localhost:8787', page, 'c1').toString(), 'ws://localhost:8787/api/v1/courses/c1/live/ws');
    expect(liveSocketUri('', Uri.parse('https://unicou.example/app/'), 'c1').toString(), 'wss://unicou.example/api/v1/courses/c1/live/ws');
  });

  test('cross-origin detection', () {
    expect(isCrossOrigin('https://unicou-api.acct.workers.dev', page), isTrue);
    expect(isCrossOrigin('', page), isFalse);
    expect(isCrossOrigin('https://unicou-app.acct.workers.dev', page), isFalse);
  });
}
