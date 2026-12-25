import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/ui/page.dart' show URefresh, URefreshable;
import '../routing/router.dart';
import '../routing/routes.dart';
import '../update/last_route.dart' show frontLocation;
import 'capabilities.dart';

/// The App's own commands, in the macOS menu bar (macos/Runner/Base.lproj/MainMenu.xib) and as keys on Windows. The
/// name is what the runner sends.
enum DesktopCommand { home, courses, questions, timetable, notifications, settings, back, refresh }

/// The Windows keys of [DesktopCommand]; a Mac has them in its menu bar. Null: none of ours.
DesktopCommand? desktopCommandFor(LogicalKeyboardKey key, {required bool control, required bool alt, required bool shift}) {
  if (shift) return null;
  if (!control && !alt && key == LogicalKeyboardKey.f5) return DesktopCommand.refresh;
  if (alt && !control && key == LogicalKeyboardKey.arrowLeft) return DesktopCommand.back;
  // AltGr arrives as Ctrl+Alt: it types characters.
  if (!control || alt) return null;
  return switch (key) {
    LogicalKeyboardKey.digit1 => DesktopCommand.home,
    LogicalKeyboardKey.digit2 => DesktopCommand.courses,
    LogicalKeyboardKey.digit3 => DesktopCommand.questions,
    LogicalKeyboardKey.digit4 => DesktopCommand.timetable,
    LogicalKeyboardKey.digit5 => DesktopCommand.notifications,
    LogicalKeyboardKey.comma => DesktopCommand.settings,
    LogicalKeyboardKey.keyR => DesktopCommand.refresh,
    _ => null,
  };
}

/// What the macOS and Windows runners do beyond a window (docs/02-SDD.md §22.83), over one small channel: the menu
/// bar's commands, files dropped on the window, a picture from the clipboard, showing a saved file in Finder / Explorer,
/// and the system's writing help, which is off while an exam is in front.
class DesktopShell {
  DesktopShell(this._ref) {
    _channel.setMethodCallHandler(_onCall);
    if (_ref.read(platformCapabilitiesProvider).platform == TargetPlatform.windows) HardwareKeyboard.instance.addHandler(_onKey);
    _ref.listen(routerProvider, (old, router) {
      old?.routerDelegate.removeListener(_onRoute);
      _router = router;
      router.routerDelegate.addListener(_onRoute);
    }, fireImmediately: true);
  }

  static const _channel = MethodChannel('com.cycleuni.unicou/desktop');

  final Ref _ref;
  final List<FileDropTarget> _targets = [];
  late GoRouter _router;
  bool _examInFront = false;

  /// The exam papers being answered, wherever they are shown (an exam also opens from the list of activities).
  final Set<Object> _papers = {};

  /// [paper] can be answered now, or no longer.
  void answering(Object paper, bool on) {
    if (on ? _papers.add(paper) : _papers.remove(paper)) _onRoute();
  }

  bool get _inExam => _papers.isNotEmpty || Routes.examOf(frontLocation(_router.routerDelegate.currentConfiguration).path) != null;

  /// macOS: Writing Tools and the like must not write exam answers. The runner starts with them allowed.
  void _onRoute() {
    final exam = _inExam;
    if (exam == _examInFront) return;
    _examInFront = exam;
    unawaited(_invoke('writingHelp', !exam));
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _router.routerDelegate.removeListener(_onRoute);
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'command':
        final command = DesktopCommand.values.asNameMap()[call.arguments];
        return command != null && run(command);
      case 'dragging':
        final over = call.arguments == true ? _target : null;
        for (final t in _targets) {
          t.dragging(t == over);
        }
      case 'drop':
        final paths = [for (final p in call.arguments as List<Object?>) p! as String];
        final target = _target;
        for (final t in _targets) {
          t.dragging(false);
        }
        if (paths.isNotEmpty) target?.drop(paths);
    }
    return null;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keys = HardwareKeyboard.instance;
    final command = desktopCommandFor(event.logicalKey, control: keys.isControlPressed, alt: keys.isAltPressed, shift: keys.isShiftPressed);
    return command != null && run(command);
  }

  /// Runs [command] unless the page in front must not be left or disturbed; false then. A command does no more than a
  /// click on the page could: an open dialog or an exam keeps everything, and unsaved work keeps its question.
  bool run(DesktopCommand command) {
    final router = _router;
    final navigator = router.routerDelegate.navigatorKey.currentState;
    if (navigator == null) return false;
    // Looks at the page on top without popping anything.
    Route<Object?>? top;
    navigator.popUntil((route) {
      top = route;
      return true;
    });
    final path = frontLocation(router.routerDelegate.currentConfiguration).path;
    if (top is PopupRoute || _inExam) return false;
    final to = switch (command) {
      DesktopCommand.home => Routes.home,
      DesktopCommand.courses => Routes.courses,
      DesktopCommand.questions => Routes.questions,
      DesktopCommand.timetable => Routes.timetable,
      DesktopCommand.notifications => Routes.notifications,
      DesktopCommand.settings => Routes.me,
      DesktopCommand.back || DesktopCommand.refresh => null,
    };
    if (command == DesktopCommand.back) {
      unawaited(router.routerDelegate.popRoute());
      return true;
    }
    if (command == DesktopCommand.refresh) return _refresh(navigator.context);
    if (!_leavable.hasMatch(path) || top?.popDisposition == RoutePopDisposition.doNotPop) return false;
    if (path != to) router.go(to!);
    return true;
  }

  /// The pages the sidebar leaves with one click: the top-level ones, a course and its tabs. Editors and forms are
  /// deeper, and are left with Back, which asks about unsaved work.
  static final _leavable = RegExp(r'^/(home|courses|questions|timetable|notifications|me)/?$|^/courses/[^/]+(/[^/]+)?/?$');

  /// What pulling the page down does, for a mouse; pages that cannot be pulled say what to read ([URefreshable]).
  static bool _refresh(BuildContext root) {
    final found = <Future<void> Function()>[];
    void visit(Element e) {
      final w = e.widget;
      final read = switch (w) {
        URefresh() => w.onRefresh,
        URefreshable() => w.onRefresh,
        _ => null,
      };
      if (read != null) {
        // Not a page underneath, nor a tab kept alive behind the one shown.
        if (TickerMode.valuesOf(e).enabled && Visibility.of(e) && (ModalRoute.of(e)?.isCurrent ?? true)) found.add(read);
        return;
      }
      if (w is Offstage && w.offstage) return;
      e.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    for (final read in found) {
      unawaited(read().then<void>((_) {}, onError: (Object _) {}));
    }
    return found.isNotEmpty;
  }

  /// The page in front that takes files now, the latest one first.
  FileDropTarget? get _target {
    for (final t in _targets.reversed) {
      if (t.accepts()) return t;
    }
    return null;
  }

  void addTarget(FileDropTarget target) {
    _targets.add(target);
    if (_targets.length == 1) unawaited(_invoke('acceptDrops', true));
  }

  void removeTarget(FileDropTarget target) {
    if (_targets.remove(target) && _targets.isEmpty) unawaited(_invoke('acceptDrops', false));
  }

  /// The picture on the clipboard as PNG; null when there is none.
  Future<Uint8List?> clipboardImage() async {
    try {
      return await _channel.invokeMethod<Uint8List>('clipboardImage');
    } on Object {
      return null;
    }
  }

  /// Opens Finder / Explorer with the file selected.
  Future<void> reveal(String path) => _invoke('reveal', path);

  Future<void> _invoke(String method, Object? arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on Object {
      // No runner support (tests): the feature is simply not there.
    }
  }
}

/// A place that takes dropped files (see `FileDropArea`).
abstract interface class FileDropTarget {
  bool accepts();
  void dragging(bool over);
  void drop(List<String> paths);
}

/// Null on phones and the web. Watched by the app's root, so the menu bar works from the start.
final desktopShellProvider = Provider<DesktopShell?>((ref) {
  final caps = ref.watch(platformCapabilitiesProvider);
  if (!caps.isDesktop || caps.platform == TargetPlatform.linux) return null;
  final shell = DesktopShell(ref);
  ref.onDispose(shell.dispose);
  return shell;
});
