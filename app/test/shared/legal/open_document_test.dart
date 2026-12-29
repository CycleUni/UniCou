import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/legal/same_site_link.dart';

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

  test('a link from the help centre to the app or the demo on its host goes out', () {
    expect(sameSiteLink(page, Uri.parse('http://localhost:5173/')), isNull);
    expect(sameSiteLink(page, Uri.parse('http://localhost:5173/demo/?lang=zh')), isNull);
    expect(sameSiteLink(page, Uri.parse('http://localhost:5173/aboutus')), isNull);
  });

  test('a browser tab gets a help-centre page with its own navigation', () {
    expect(browserUrl(page).toString(), 'http://localhost:5173/about/us?theme=dark');
    final plain = Uri.parse('http://localhost:5173/about/terms');
    expect(browserUrl(plain), plain);
    final other = Uri.parse('https://legal.example/terms?embed');
    expect(browserUrl(other), other);
  });

  test('a page opened without a query passes links on untouched', () {
    final link = Uri.parse('https://legal.example/terms');
    expect(sameSiteLink(Uri.parse('https://legal.example/privacy'), link), link);
  });
}
