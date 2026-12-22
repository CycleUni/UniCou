import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web: [callback] runs when the browser brings this page back from its back/forward cache (`pageshow` with
/// `persisted`), e.g. Back from a full-page sign-in redirect. The page is restored with its Dart state intact,
/// so a busy flag set before leaving would otherwise spin forever with every button disabled. A back that is not
/// served from the cache is a full reload and needs no callback. Returns a function that stops listening.
void Function() onPageRestored(void Function() callback) {
  final JSFunction handler = ((web.PageTransitionEvent event) {
    if (event.persisted) callback();
  }).toJS;
  web.window.addEventListener('pageshow', handler);
  return () => web.window.removeEventListener('pageshow', handler);
}
