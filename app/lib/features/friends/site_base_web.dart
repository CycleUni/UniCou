import 'package:web/web.dart' as web;

/// The page's `<base href>` resolved (`https://host/` in root mode, `https://host/app/` in route mode).
Uri? pageBaseUri() => Uri.tryParse(web.document.baseURI);
