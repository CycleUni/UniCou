import 'package:web/web.dart' as web;

/// Sets the page's background and its `theme-color`.
void paintPageGround(String cssColor) {
  (web.document.documentElement as web.HTMLElement?)?.style.backgroundColor = cssColor;
  web.document.body?.style.backgroundColor = cssColor;
  // Browsers take the first theme-color tag: index.html's. The engine writes its own further down (#flutterweb-theme,
  // the accent colour, on every title change), which therefore never shows.
  (web.document.querySelector('meta[name="theme-color"]') as web.HTMLMetaElement?)?.content = cssColor;
}
