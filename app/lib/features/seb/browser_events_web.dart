import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'seb_repository.dart';

/// Listens to the page for what the teacher asked to be told about and calls [report] with the kind the API knows.
/// Returns the function that stops listening.
void Function() listenBrowserEvents(BrowserChecks checks, void Function(String kind) report) {
  final stops = <void Function()>[];
  void on(web.EventTarget target, String type, String kind, [bool Function()? when]) {
    final fn = ((web.Event _) {
      if (when == null || when()) report(kind);
    }).toJS;
    target.addEventListener(type, fn);
    stops.add(() => target.removeEventListener(type, fn));
  }

  if (checks.tabSwitch) {
    on(web.document, 'visibilitychange', 'tab_switch', () => web.document.visibilityState == 'hidden');
    on(web.window, 'blur', 'tab_switch');
  }
  if (checks.clipboard) {
    for (final t in const ['copy', 'cut', 'paste']) {
      on(web.document, t, 'clipboard');
    }
  }
  if (checks.contextMenu) on(web.document, 'contextmenu', 'context_menu');
  // Leaving full screen only counts when the page was in it: entering fires the same event.
  if (checks.fullscreen) on(web.document, 'fullscreenchange', 'fullscreen_exit', () => web.document.fullscreenElement == null);
  return () {
    for (final s in stops) {
      s();
    }
  };
}
