import 'dart:async';

import 'package:flutter/foundation.dart';

/// Things the device noticed during an exam besides leaving the page (SDD §22.28 / §22.68), as the exam monitor sends
/// them (`kind`, and `action` for the clipboard): paste / copy / cut / drop, printing, several screens and leaving the
/// full screen the exam asked for on the Web, a blurred browser window, and in the App the paper shown beside another app
/// (split screen, Split View, Slide Over, Stage Manager), a screenshot, a screen recording or mirroring. The browser
/// checks and the native protections call [report]; the exam monitor listens to [monitorSignals] and folds what it hears
/// into a few events, record only (D-07).
enum MonitorSignal {
  paste('clipboard', 'paste'),

  /// A paste of what had been copied on this very paper ([PaperClipboard]).
  pasteInternal('clipboard', 'paste', true),
  copy('clipboard', 'copy'),
  cut('clipboard', 'cut'),

  /// Text dragged into a field and dropped there; [dropInternal] is the paper's own.
  drop('clipboard', 'drop'),
  dropInternal('clipboard', 'drop', true),
  print('print'),

  /// The browser says the desktop spans several screens.
  multiScreen('multi_screen'),
  fullscreenExit('fullscreen_exit'),
  blur('blur'),
  multiWindow('multi_window'),
  screenshot('screenshot'),
  recording('recording'),

  /// Time the paper was open but not in the full screen it asks for.
  noFullscreen('no_fullscreen'),

  /// UniCou's own camera, photo or file picker kept the paper off the screen, within its allowance.
  picker('picker');

  const MonitorSignal(this.kind, [this.action, this.internal = false]);

  /// The API's `kind`.
  final String kind;

  /// The API's `action` (clipboard only).
  final String? action;

  /// The API's `internal`.
  final bool internal;
}

/// Tells a paste or a drop of the paper's own text from one of something else. What was copied or dragged is kept in
/// memory only, while the paper is open: it is never stored, sent or logged.
class PaperClipboard {
  /// The clipboard's history can bring back more than the last one.
  static const _most = 50;
  final Set<String> _texts = {};

  static String _plain(String text) => text.replaceAll('\r\n', '\n').trim();

  void copied(String text) {
    final t = _plain(text);
    if (t.isEmpty) return;
    _texts
      ..remove(t)
      ..add(t);
    if (_texts.length > _most) _texts.remove(_texts.first);
  }

  /// [text] is what is being pasted or dropped (empty: a picture, or nothing that can be read).
  bool holds(String text) => _texts.contains(_plain(text));
}

/// [text] as a CSS string, quotes included, for a `content` rule: whatever could end the string, the rule or the style
/// element is written as its code.
String cssString(String text) =>
    '"${text.replaceAllMapped(RegExp(r'[\x00-\x1f\x7f"\\<>]'), (m) => '\\${m[0]!.codeUnitAt(0).toRadixString(16)} ')}"';

final StreamController<MonitorSignal> _signals = StreamController<MonitorSignal>.broadcast();

/// Every signal reported on this device; nothing is kept for a late listener.
Stream<MonitorSignal> get monitorSignals => _signals.stream;

/// Reports one signal to whoever listens (nobody outside a monitored exam).
void report(MonitorSignal s) => _signals.add(s);

/// How long UniCou's own camera, photo or file picker may keep the paper off the screen before it counts as leaving
/// after all (SDD §22.68): a longer one is still recorded, marked as having begun in the picker.
const ownPickerAllowance = Duration(minutes: 2);

int _pickers = 0;

/// UniCou's own picker is open right now (an answer upload's camera, photo library or file dialog).
bool get ownPickerOpen => _pickers > 0;

/// [ownPickerOpen], but no longer than [ownPickerAllowance]: a browser that never says a picker was closed must not
/// excuse the rest of the exam.
ValueListenable<bool> get ownPickerExcuses => _excuses;
int _excused = 0;
final ValueNotifier<bool> _excuses = ValueNotifier(false);

/// Runs [open] (a picker of UniCou's own) with [ownPickerOpen] set, so the exam monitor does not take the camera or
/// the file dialog for the student leaving the paper.
Future<T> whileOwnPicker<T>(Future<T> Function() open) async {
  _pickers++;
  _excused++;
  _excuses.value = true;
  void over() {
    _excused--;
    _excuses.value = _excused > 0;
  }

  final allowance = Timer(ownPickerAllowance, over);
  try {
    return await open();
  } finally {
    _pickers--;
    if (allowance.isActive) {
      allowance.cancel();
      over();
    }
  }
}
