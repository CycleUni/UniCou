import 'dart:async';

/// Things the device noticed during an exam besides leaving the page (SDD §22.28 / §22.60), as the exam monitor sends
/// them (`kind`, and `action` for the clipboard): paste / copy / cut and leaving the full screen the exam asked for on
/// the Web, a blurred browser window, and in the App the paper shown beside another app (split screen, Split View,
/// Slide Over, Stage Manager), a screenshot, a screen recording or mirroring. The browser checks and the native
/// protections call [report]; the exam monitor listens to [monitorSignals] and folds what it hears into a few events,
/// record only (D-07).
enum MonitorSignal {
  paste('clipboard', 'paste'),
  copy('clipboard', 'copy'),
  cut('clipboard', 'cut'),
  fullscreenExit('fullscreen_exit'),
  blur('blur'),
  multiWindow('multi_window'),
  screenshot('screenshot'),
  recording('recording');

  const MonitorSignal(this.kind, [this.action]);

  /// The API's `kind`.
  final String kind;

  /// The API's `action` (clipboard only).
  final String? action;
}

final StreamController<MonitorSignal> _signals = StreamController<MonitorSignal>.broadcast();

/// Every signal reported on this device; nothing is kept for a late listener.
Stream<MonitorSignal> get monitorSignals => _signals.stream;

/// Reports one signal to whoever listens (nobody outside a monitored exam).
void report(MonitorSignal s) => _signals.add(s);

/// How long UniCou's own camera, photo or file picker may keep the paper off the screen before it counts as leaving
/// after all (SDD §22.60): a longer one is still recorded, marked as having begun in the picker.
const ownPickerAllowance = Duration(minutes: 2);

int _pickers = 0;

/// UniCou's own picker is open right now (an answer upload's camera, photo library or file dialog).
bool get ownPickerOpen => _pickers > 0;

/// Runs [open] (a picker of UniCou's own) with [ownPickerOpen] set, so the exam monitor does not take the camera or
/// the file dialog for the student leaving the paper.
Future<T> whileOwnPicker<T>(Future<T> Function() open) async {
  _pickers++;
  try {
    return await open();
  } finally {
    _pickers--;
  }
}
