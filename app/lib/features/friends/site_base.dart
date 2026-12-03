import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/env.dart';
import 'site_base_stub.dart' if (dart.library.js_interop) 'site_base_web.dart';

/// Where share links point (`<site base>/@username`, SDD §22.13), always ending in `/`:
///  - Web: the page's own `<base href>` — whichever host serves the app (workers.dev, the custom domain), and
///    the `/app/` prefix in route mode;
///  - native: the origin of `API_BASE` (SITE_ORIGIN in release builds, see tool/defines.dart), where the
///    Worker serves the Web app at the root.
Uri siteBase({Uri? page, String apiBase = Env.apiBase}) {
  final from = page ?? Uri.parse(apiBase.isEmpty ? Uri.base.origin : apiBase);
  return Uri(scheme: from.scheme, host: from.host, port: from.hasPort ? from.port : null, path: page == null ? '/' : _dir(page.path));
}

String _dir(String path) => path.endsWith('/') ? path : path.substring(0, path.lastIndexOf('/') + 1);

final siteBaseProvider = Provider<Uri>((ref) => siteBase(page: pageBaseUri()));
