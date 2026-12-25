/// The second browser window a teacher projects in, beside the console (web on a computer).
abstract class ProjectorWindow {
  /// This window is that second window: leaving the projector closes it instead of showing a second console.
  bool get isOwn;

  /// The window this page opened is still there.
  bool get isOpen;

  /// Opens the App's [location] in the window, or reuses the one already open. Must run inside the tap, before any
  /// `await`, or the browser takes it for an unasked pop-up. False when the browser blocked it.
  bool open(String location);

  /// Closes this window (only when [isOwn]). A browser may refuse; the page then simply goes on.
  void close();
}
