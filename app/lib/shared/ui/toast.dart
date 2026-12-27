import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import 'button.dart';
import 'keep_clear.dart';
import 'notice.dart';
import 'notice_dock.dart';

/// How a toast is graded (D23): the colours and icon of its card ([UNotice]). [error] stays longer and is never replaced by a
/// success or info toast.
enum UToastKind { info, success, error }

Duration _defaultDuration(UToastKind kind) => kind == UToastKind.error ? const Duration(seconds: 8) : const Duration(seconds: 4);

/// A short note floating at the bottom of the screen, above the bars there (in the right-hand corner of a window wider than a phone): one optional action. A new info/success toast replaces the one showing; an error toast queues behind a showing error
/// and ahead of queued info/success toasts, and pre-empts a showing info/success toast. It stays [duration]
/// (4 seconds, or 8 for [UToastKind.error]), or until the action is tapped.
void showToast(
  BuildContext context,
  String message, {
  UToastKind kind = UToastKind.info,
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
  String? detail,
  String? copyText,
  String? copyLabel,
  String? copiedLabel,
  Key? key,
}) => UToaster.of(context).show(
  message,
  kind: kind,
  actionLabel: actionLabel,
  onAction: onAction,
  duration: duration,
  detail: detail,
  copyText: copyText,
  copyLabel: copyLabel,
  copiedLabel: copiedLabel,
  key: key,
);

/// A success toast: check icon and success ground. Queued behind a showing error toast.
void showSuccessToast(BuildContext context, String message, {String? actionLabel, VoidCallback? onAction, Duration? duration, Key? key}) =>
    showToast(context, message, kind: UToastKind.success, actionLabel: actionLabel, onAction: onAction, duration: duration, key: key);

/// An error toast for [error]: the mapped message from [ErrorCodeMapper], or, when the error code is
/// unknown to this build, the generic message plus the raw error code with a copy button for support.
/// [message] overrides the headline (for example, naming the export that failed) while an unknown code
/// still shows below it.
void showErrorToast(
  BuildContext context,
  Object error, {
  String? message,
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
  Key? key,
}) => UToaster.of(context).showError(
  AppLocalizations.of(context),
  error,
  message: message,
  actionLabel: actionLabel,
  onAction: onAction,
  duration: duration,
  key: key,
);

/// Shows toasts on one overlay. Take it before an `await` (like a messenger) and show after, without needing
/// the widget's context to still be mounted: `final toast = UToaster.of(context); await …; toast.show('…');`
class UToaster {
  const UToaster(this._overlay);

  /// The app's root overlay above [context]; a no-op toaster when there is none.
  factory UToaster.of(BuildContext context) => UToaster(Overlay.maybeOf(context, rootOverlay: true));

  final OverlayState? _overlay;

  void show(
    String message, {
    UToastKind kind = UToastKind.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    String? detail,
    String? copyText,
    String? copyLabel,
    String? copiedLabel,
    Key? key,
  }) {
    final overlay = _overlay;
    if (overlay == null || !overlay.mounted) return;
    _submit(
      _ToastRequest(
        overlay: overlay,
        message: message,
        kind: kind,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: duration ?? _defaultDuration(kind),
        detail: detail,
        copyText: copyText,
        copyLabel: copyLabel,
        copiedLabel: copiedLabel,
        key: key,
      ),
    );
  }

  void showSuccess(String message, {String? actionLabel, VoidCallback? onAction, Duration? duration, Key? key}) =>
      show(message, kind: UToastKind.success, actionLabel: actionLabel, onAction: onAction, duration: duration, key: key);

  /// The [showErrorToast] form for a toaster taken before an `await`; [l10n] is captured by the caller.
  void showError(
    AppLocalizations l10n,
    Object error, {
    String? message,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
    Key? key,
  }) {
    final code = error is AppError ? error.code : error.runtimeType.toString();
    final known = error is AppError ? ErrorCodeMapper.detailed(l10n, error) : null;
    // D53: the request id joins the unknown-code detail (D23); either one is copyable for support.
    final detail = ErrorCodeMapper.supportDetail(l10n, error) ?? (known == null ? l10n.toastErrorCode(code) : null);
    final copyText = error is AppError && error.requestId != null ? error.requestId : (known == null ? code : null);
    show(
      message ?? known ?? l10n.errorGeneric,
      kind: UToastKind.error,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
      detail: detail,
      copyText: copyText,
      copyLabel: copyText == null ? null : l10n.copy,
      copiedLabel: copyText == null ? null : l10n.copied,
      key: key,
    );
  }
}

/// One toast waiting for, or holding, the overlay. The queue is process-wide: every overlay shows the
/// same single toast, as before.
class _ToastRequest {
  _ToastRequest({
    required this.overlay,
    required this.message,
    required this.kind,
    required this.duration,
    this.actionLabel,
    this.onAction,
    this.detail,
    this.copyText,
    this.copyLabel,
    this.copiedLabel,
    this.key,
  });

  final OverlayState overlay;
  final String message;
  final UToastKind kind;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? detail;
  final String? copyText;
  final String? copyLabel;
  final String? copiedLabel;
  final Key? key;
  OverlayEntry? entry;

  bool sameAs(_ToastRequest other) => message == other.message && kind == other.kind && detail == other.detail;
}

_ToastRequest? _current;
final _queue = <_ToastRequest>[];

/// At most this many toasts wait behind the one showing; further info/success toasts are dropped and
/// further errors displace the oldest queued non-error (or the oldest error when only errors wait).
const _maxQueued = 4;

void _submit(_ToastRequest request) {
  _queue.removeWhere((q) => !q.overlay.mounted);
  var current = _current;
  if (current != null && !current.overlay.mounted) {
    _remove(current);
    _current = null;
    current = null;
  }
  if (current != null && current.sameAs(request)) return;
  if (_queue.any(request.sameAs)) return;
  if (current == null) {
    _display(request);
    return;
  }
  if (request.kind == UToastKind.error && current.kind != UToastKind.error) {
    // An error pre-empts a showing info/success toast; queued toasts keep their place behind it.
    _remove(current);
    _current = null;
    _display(request);
    return;
  }
  if (current.kind == UToastKind.error || request.kind == UToastKind.error || _queue.isNotEmpty) {
    _enqueue(request);
    return;
  }
  // Two info/success toasts with nothing waiting: the newer replaces the older, as before D23.
  _remove(current);
  _current = null;
  _display(request);
}

void _enqueue(_ToastRequest request) {
  if (_queue.length >= _maxQueued) {
    final drop = _queue.indexWhere((q) => q.kind != UToastKind.error);
    if (drop >= 0) {
      _queue.removeAt(drop);
    } else if (request.kind == UToastKind.error) {
      _queue.removeAt(0);
    } else {
      return;
    }
  }
  if (request.kind == UToastKind.error) {
    final firstNonError = _queue.indexWhere((q) => q.kind != UToastKind.error);
    _queue.insert(firstNonError < 0 ? _queue.length : firstNonError, request);
  } else {
    _queue.add(request);
  }
}

void _display(_ToastRequest request) {
  _current = request;
  final entry = OverlayEntry(
    builder: (_) => UToast(
      key: request.key,
      message: request.message,
      kind: request.kind,
      actionLabel: request.actionLabel,
      onAction: request.onAction,
      duration: request.duration,
      detail: request.detail,
      copyText: request.copyText,
      copyLabel: request.copyLabel,
      copiedLabel: request.copiedLabel,
      onDone: () => _finish(request),
    ),
  );
  request.entry = entry;
  request.overlay.insert(entry);
  final announcement = request.detail == null ? request.message : '${request.message} ${request.detail}';
  SemanticsService.sendAnnouncement(View.of(request.overlay.context), announcement, Directionality.of(request.overlay.context)).ignore();
}

void _remove(_ToastRequest request) {
  final entry = request.entry;
  if (entry != null && entry.mounted) entry.remove();
  request.entry = null;
}

void _finish(_ToastRequest request) {
  _remove(request);
  if (!identical(_current, request)) return;
  _current = null;
  while (_queue.isNotEmpty) {
    final next = _queue.removeAt(0);
    if (next.overlay.mounted) {
      _display(next);
      return;
    }
  }
}

/// Removes the toast on screen and drops any queued toasts.
void hideToast() {
  _queue.clear();
  final current = _current;
  _current = null;
  if (current != null) _remove(current);
}

/// The toast on screen (shown with [showToast]); public so tests can look for any toast by type.
class UToast extends StatefulWidget {
  const UToast({
    super.key,
    required this.message,
    required this.duration,
    required this.onDone,
    this.kind = UToastKind.info,
    this.actionLabel,
    this.onAction,
    this.detail,
    this.copyText,
    this.copyLabel,
    this.copiedLabel,
  });

  final String message;
  final UToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final VoidCallback onDone;

  /// A second line under [message], for example the raw error code of an unknown error.
  final String? detail;

  /// When set with [copyLabel], a copy button beside [detail] copies this text.
  final String? copyText;
  final String? copyLabel;
  final String? copiedLabel;

  @override
  State<UToast> createState() => _UToastState();
}

class _UToastState extends State<UToast> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
  Timer? _timer;
  bool _copied = false;
  bool _closing = false;

  /// What it must not lie on, as of the last frame.
  Set<Rect> _clear = const {};

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _close);
    _clear = UKeepClear.rects();
    WidgetsBinding.instance.addPostFrameCallback(_look);
  }

  Set<Rect> _seen = const {};

  /// After every frame, as the page below may change under it. It moves only once they stand still: not along with a scroll.
  void _look(Duration _) {
    if (!mounted) return;
    final now = UKeepClear.rects();
    if (!setEquals(now, _seen)) {
      _seen = now;
      WidgetsBinding.instance.scheduleFrame();
    } else if (!setEquals(now, _clear)) {
      setState(() => _clear = now);
    }
    WidgetsBinding.instance.addPostFrameCallback(_look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
    } else if (_in.value == 0) {
      _in.forward().ignore();
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    if (!mounted) return;
    if (!MediaQuery.disableAnimationsOf(context)) await _in.reverse().orCancel.catchError((_) {});
    widget.onDone();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.copyText!));
    if (!mounted) return;
    setState(() => _copied = true);
    // Keep the copied state readable without restarting the full error duration.
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 4), _close);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final corner = !WindowSize.of(context).isCompact;
    // Clears UNavBar on a phone (84 dp above the safe area: 12 bottom + 64 capsule + 8 top); buttons of the page itself are in [_clear].
    final clearance = corner ? 24.0 : 92.0;
    final bottom = keyboard > 0 ? math.max(keyboard, padding.bottom) + 8 : padding.bottom + clearance;
    return Positioned.fill(
      child: SafeArea(
        top: false,
        bottom: false,
        child: CustomSingleChildLayout(
          delegate: _ToastPlace(
            top: padding.top + 8,
            bottom: bottom,
            side: MediaQuery.paddingOf(context).left,
            corner: corner,
            clear: _clear,
          ),
          child: FadeTransition(
            opacity: _in,
            child: SafeSlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(_in),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: corner ? UNoticeDock.cornerWidth : 560),
                child: SingleChildScrollView(
                  child: UNotice(
                    liveRegion: true,
                    kind: switch (widget.kind) {
                      UToastKind.info => UNoticeKind.info,
                      UToastKind.success => UNoticeKind.success,
                      UToastKind.error => UNoticeKind.danger,
                    },
                    message: Text(widget.message),
                    detail: widget.detail == null ? null : Text(widget.detail!),
                    actions: [
                      if (widget.copyText != null && widget.copyLabel != null)
                        UButton.quiet(
                          compact: true,
                          icon: _copied ? AppIcons.check : AppIcons.copy,
                          onPressed: _copy,
                          label: Text(_copied ? (widget.copiedLabel ?? widget.copyLabel!) : widget.copyLabel!),
                        ),
                      if (widget.actionLabel != null)
                        UButton.quiet(
                          compact: true,
                          onPressed: () {
                            widget.onAction?.call();
                            _close().ignore();
                          },
                          label: Text(widget.actionLabel!),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In the middle, or at the right when [corner]; [bottom] above the edge, or higher where buttons are ([clear], in screen coordinates; [side] is the inset at the
/// left of this layout). Never off the screen: with no room above them it stays where it was.
class _ToastPlace extends SingleChildLayoutDelegate {
  const _ToastPlace({required this.top, required this.bottom, required this.side, required this.corner, required this.clear});

  final double top;
  final double bottom;
  final double side;
  final bool corner;
  final Set<Rect> clear;

  static const _gap = 8.0;

  /// The height it may take, always some: a keyboard on a very low window leaves next to none.
  double _room(double height) => math.max(math.min(48, height), height - bottom - top);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.max(0, constraints.maxWidth - 32), maxHeight: _room(constraints.maxHeight));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final base = math.max(0.0, size.height - bottom - childSize.height);
    final x = corner ? math.max(0.0, size.width - childSize.width - 24) : (size.width - childSize.width) / 2;
    var y = base;
    // From the lowest up: getting out of one's way may put it on the next.
    for (final r in clear.toList()..sort((a, b) => b.bottom.compareTo(a.bottom))) {
      if (r.inflate(_gap).overlaps(Offset(x + side, y) & childSize)) y = r.top - _gap - childSize.height;
    }
    return Offset(x, y < top ? base : y);
  }

  @override
  bool shouldRelayout(_ToastPlace old) =>
      old.top != top || old.bottom != bottom || old.side != side || old.corner != corner || !setEquals(old.clear, clear);
}
