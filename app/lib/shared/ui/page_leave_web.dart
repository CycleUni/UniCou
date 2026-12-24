import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Reloading or closing the tab asks first (the browser's own words) while [dirty].
void warnBeforeUnload(bool Function() dirty) {
  web.window.addEventListener(
    'beforeunload',
    ((web.Event e) {
      if (dirty()) e.preventDefault();
    }).toJS,
  );
}
