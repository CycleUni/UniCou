import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'monitor_signals.dart';

/// The papers already said to be on several screens.
final _severalScreens = <String>{};

/// Listens to the page for copy, cut, paste and drop, for printing, for a desktop of several screens and for leaving the
/// full screen it had entered, and calls [report]. Returns the function that stops listening. Record only: nothing is
/// prevented. The text itself goes no further than [PaperClipboard], which tells whether a paste or a drop is of what was
/// copied or dragged here. A full screen that ends for UniCou's own picker is not left. Listening again for the same
/// [paper] does not say once more that there are several screens already.
void Function() listenBrowserSignals(void Function(MonitorSignal) report, {required String paper}) {
  final stops = <void Function()>[];
  final copied = PaperClipboard();
  void on(String type, void Function(web.Event) fn, [web.EventTarget? target]) {
    final at = target ?? web.document;
    final js = ((web.Event e) => fn(e)).toJS;
    at.addEventListener(type, js);
    stops.add(() => at.removeEventListener(type, js));
  }

  on('copy', (e) {
    copied.copied(_selected(e));
    report(MonitorSignal.copy);
  });
  on('cut', (e) {
    copied.copied(_selected(e));
    report(MonitorSignal.cut);
  });
  on('paste', (e) {
    final text = e.isA<web.ClipboardEvent>() ? (e as web.ClipboardEvent).clipboardData?.getData('text/plain') : null;
    report(copied.holds(text ?? '') ? MonitorSignal.pasteInternal : MonitorSignal.paste);
  });
  on('dragstart', (e) => copied.copied(_selected(e)));
  on('drop', (e) {
    final path = e.composedPath().toDart;
    final into = path.isEmpty ? null : path.first;
    if (into == null || !(into.isA<web.HTMLTextAreaElement>() || into.isA<web.HTMLInputElement>())) return;
    // Only into the field in use, told before the drop moves the focus: with the accessibility tree on every field is in
    // the page, and one without the focus takes nothing. With another window in front Flutter has given up its focus, so
    // a drop from there goes into no answer and is not recorded.
    if (!into.strictEquals((into as web.Node).getRootNode().getProperty<JSAny?>('activeElement'.toJS)).toDart) return;
    final text = e.isA<web.DragEvent>() ? (e as web.DragEvent).dataTransfer?.getData('text/plain') ?? '' : '';
    if (text.isEmpty) return;
    report(copied.holds(text) ? MonitorSignal.dropInternal : MonitorSignal.drop);
  });
  on('beforeprint', (_) => report(MonitorSignal.print), web.window);
  // Chromium alone tells of it, and only in a secure context; no permission is asked for.
  try {
    final screen = web.window.screen;
    if (screen.has('isExtended')) {
      bool extended() => screen.getProperty<JSAny?>('isExtended'.toJS).dartify() == true;
      var several = extended();
      if (several && _severalScreens.add(paper)) report(MonitorSignal.multiScreen);
      on('change', (_) {
        final now = extended();
        if (now && !several) {
          _severalScreens.add(paper);
          report(MonitorSignal.multiScreen);
        }
        several = now;
      }, screen as web.EventTarget);
    }
  } on Object {
    // An odd `screen`: everything else is listened to all the same.
  }
  // Entering fires the same event: only a change from full screen to none is leaving it.
  var full = web.document.fullscreenElement != null;
  on('fullscreenchange', (_) {
    final now = web.document.fullscreenElement != null;
    if (full && !now && !ownPickerExcuses.value) report(MonitorSignal.fullscreenExit);
    full = now;
  });
  return () {
    for (final s in stops) {
      s();
    }
  };
}

/// What is selected where a copy or cut happens: in the field, or on the page.
String _selected(web.Event e) {
  final path = e.composedPath().toDart;
  for (final at in [path.isEmpty ? null : path.first, web.document.activeElement]) {
    if (at == null) continue;
    if (at.isA<web.HTMLTextAreaElement>()) {
      final f = at as web.HTMLTextAreaElement;
      return f.value.substring(f.selectionStart, f.selectionEnd);
    }
    if (at.isA<web.HTMLInputElement>()) {
      final f = at as web.HTMLInputElement;
      final from = f.selectionStart, to = f.selectionEnd;
      return from == null || to == null ? '' : f.value.substring(from, to);
    }
  }
  return web.document.getSelection()?.toString() ?? '';
}

/// Makes a print of the page show [text] alone; nothing on screen changes. Returns the function that ends it.
void Function() blankPrint(String text) {
  final style = web.HTMLStyleElement()
    ..textContent =
        '@media print { html, body { background: #fff !important; } body > * { display: none !important; } '
        'body::before { content: ${cssString(text)}; display: block !important; visibility: visible !important; '
        'white-space: pre-wrap; padding: 2em; font: 16pt sans-serif; color: #000; background: #fff; } }';
  web.document.head?.appendChild(style);
  return () => style.remove();
}

/// Whether the page has the focus: it can be in view while another window is in use.
bool browserPageFocused() => web.document.hasFocus();

/// Calls [fn] whenever the browser window gets the focus. Returns the function that stops it.
void Function() listenBrowserFocus(void Function() fn) {
  final js = ((web.Event _) => fn()).toJS;
  web.window.addEventListener('focus', js);
  return () => web.window.removeEventListener('focus', js);
}

String _tabLock(String tab) => 'uc-exam-monitor-$tab';

/// The browser's locks between tabs; null in one that has none.
web.LockManager? get _locks {
  final navigator = web.window.navigator;
  return navigator.has('locks') ? navigator.locks : null;
}

/// Marks [tab] as open in this browser until the returned function is called or the page is gone: the browser lets go of
/// a lock by itself then.
void Function() holdBrowserTab(String tab) {
  final over = Completer<JSAny?>();
  void close() {
    if (!over.isCompleted) over.complete(null);
  }

  final hold = ((JSAny? _) => over.future.toJS).toJS;
  try {
    _locks?.request(_tabLock(tab), hold).toDart.ignore();
  } on Object {
    // Other tabs take this one for closed.
  }
  return close;
}

/// Whether some tab holds [tab] ([holdBrowserTab]); false when the browser cannot tell.
Future<bool> browserTabOpen(String tab) async {
  try {
    final now = await _locks?.query().toDart;
    return now?.held.toDart.any((l) => l.name == _tabLock(tab)) ?? false;
  } on Object {
    return false;
  }
}

final ValueNotifier<bool> _fullscreen = () {
  final n = ValueNotifier(web.document.fullscreenElement != null);
  web.document.addEventListener('fullscreenchange', ((web.Event _) => n.value = web.document.fullscreenElement != null).toJS);
  return n;
}();

/// Whether the page is in full screen now, kept up to date.
ValueListenable<bool> get browserFullscreen => _fullscreen;

/// Whether this browser has a full screen at all (Safari on an iPhone has none).
bool get browserFullscreenSupported => web.document.getProperty<JSAny?>('fullscreenEnabled'.toJS).dartify() == true;

/// Asks the browser for full screen; must run inside a tap (user activation), so nothing is awaited before. False when the
/// browser has none (an iPhone's Safari) or refuses.
Future<bool> enterBrowserFullscreen() async {
  final root = web.document.documentElement;
  if (root == null || !browserFullscreenSupported) return false;
  try {
    await root.requestFullscreen().toDart;
  } on Object {
    // Refused.
  }
  return web.document.fullscreenElement != null;
}
