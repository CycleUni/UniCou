import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/legal/open_document_native.dart';

void main() {
  final page = Uri.parse('http://localhost:5173/about/us?embed&theme=dark');

  test('a link within the help centre stays in the app, in embed mode and the same theme', () {
    final to = sameSiteLink(page, Uri.parse('http://localhost:5173/about/faq#q1'))!;
    expect(to.path, '/about/faq');
    expect(to.fragment, 'q1');
    expect(to.queryParameters, {'embed': '', 'theme': 'dark'});
  });

  test('another site or scheme goes out', () {
    expect(sameSiteLink(page, Uri.parse('https://github.com/CycleUni')), isNull);
    expect(sameSiteLink(page, Uri.parse('http://localhost:8080/about/faq')), isNull);
    expect(sameSiteLink(page, Uri.parse('mailto:hi@example.com')), isNull);
  });

  test('a page opened without a query passes links on untouched', () {
    final link = Uri.parse('https://legal.example/terms');
    expect(sameSiteLink(Uri.parse('https://legal.example/privacy'), link), link);
  });
}
