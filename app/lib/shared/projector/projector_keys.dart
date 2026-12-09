import 'package:flutter/services.dart';

/// What a key does on a projector page.
enum ProjectorKey { next, previous, exit, fullscreen }

/// Pure: the action for [key], `null` if it is none of ours. Space, → and PageDown (what a presentation clicker
/// sends) go on; ← and PageUp go back; Esc leaves; F toggles full screen. With Ctrl, Alt or Meta held nothing
/// is ours (Ctrl+F stays the browser's find).
ProjectorKey? projectorKeyFor(LogicalKeyboardKey key, {bool control = false, bool alt = false, bool meta = false}) {
  if (control || alt || meta) return null;
  if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.pageDown) {
    return ProjectorKey.next;
  }
  if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.pageUp) return ProjectorKey.previous;
  if (key == LogicalKeyboardKey.escape) return ProjectorKey.exit;
  if (key == LogicalKeyboardKey.keyF) return ProjectorKey.fullscreen;
  return null;
}
