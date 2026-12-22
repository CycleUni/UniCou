import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../../l10n/gen/app_localizations.dart';
import 'tappable.dart';

/// How a toast is graded (D23). [info] keeps the original ink ground; [success] and [error] carry an icon,
/// a semantic ground and border, and [error] stays longer and is never replaced by a success or info toast.
enum UToastKind { info, success, error }

Duration _defaultDuration(UToastKind kind) => kind == UToastKind.error ? const Duration(seconds: 8) : const Duration(seconds: 4);

/// A short note at the top of the screen, like a line pencilled in the page's header margin: one optional
/// action. A new info/success toast replaces the one showing; an error toast queues behind a showing error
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
    final known = error is AppError ? ErrorCodeMapper.knownMessage(l10n, code) : null;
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

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _close);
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
    final c = context.appColors;
    final p = c.palette;
    final text = Theme.of(context).textTheme;
    final mq = MediaQuery.of(context);
    final (ground, foreground, border, icon) = switch (widget.kind) {
      UToastKind.info => (p.inverse, p.onInverse, p.inverse == p.card ? p.lineStrong : null, null),
      UToastKind.success => (c.successContainer, c.onSuccessContainer, c.success, AppIcons.circleCheck),
      // Danger border with the brick-red family: an error is told apart by icon and label, not color alone.
      UToastKind.error => (c.dangerContainer, c.onDangerContainer, c.danger, AppIcons.circleAlert),
    };
    // Below the status bar / notch, over the page header: away from the thumb and the bottom navigation.
    return Positioned(
      left: 16,
      right: 16,
      top: mq.padding.top + 8,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: FadeTransition(
            opacity: _in,
            child: SafeSlideTransition(
              position: Tween<Offset>(begin: const Offset(0, -0.3), end: Offset.zero).animate(_in),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Semantics(
                  liveRegion: true,
                  container: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ground,
                      borderRadius: BorderRadius.circular(AppRadius.button),
                      border: border == null
                          ? null
                          : Border.all(color: border, width: context.ui.lineWidth * (widget.kind == UToastKind.error ? 2 : 1.5)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, widget.actionLabel == null ? 16 : 4, 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (icon != null) ...[
                            Padding(
                              padding: const EdgeInsets.only(top: 11, right: 10),
                              child: Icon(icon, size: AppIconSize.md, color: foreground),
                            ),
                          ],
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(widget.message, style: text.bodyMedium!.tinted(foreground)),
                                  if (widget.detail != null) ...[
                                    const SizedBox(height: 4),
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      children: [
                                        Text(widget.detail!, style: text.bodySmall!.tinted(foreground)),
                                        if (widget.copyText != null && widget.copyLabel != null)
                                          UTappable(
                                            onTap: _copy,
                                            semanticLabel: widget.copyLabel,
                                            builder: (_, s) => ConstrainedBox(
                                              constraints: BoxConstraints(minHeight: context.ui.minTarget, minWidth: context.ui.minTarget),
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(_copied ? AppIcons.check : AppIcons.copy, size: AppIconSize.xs, color: foreground),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      _copied ? (widget.copiedLabel ?? widget.copyLabel!) : widget.copyLabel!,
                                                      style: text.labelLarge!
                                                          .tinted(foreground)
                                                          .copyWith(
                                                            decoration:
                                                                s.contains(WidgetState.hovered) ||
                                                                    s.contains(WidgetState.pressed) ||
                                                                    s.contains(WidgetState.focused)
                                                                ? TextDecoration.underline
                                                                : null,
                                                            decorationColor: foreground,
                                                          ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          if (widget.actionLabel != null)
                            UTappable(
                              onTap: () {
                                widget.onAction?.call();
                                _close().ignore();
                              },
                              builder: (_, s) => ConstrainedBox(
                                constraints: BoxConstraints(minHeight: context.ui.minTarget, minWidth: context.ui.minTarget),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  child: Center(
                                    widthFactor: 1,
                                    child: Text(
                                      widget.actionLabel!,
                                      style: text.labelLarge!
                                          .tinted(foreground)
                                          .copyWith(
                                            decoration:
                                                s.contains(WidgetState.hovered) ||
                                                    s.contains(WidgetState.pressed) ||
                                                    s.contains(WidgetState.focused)
                                                ? TextDecoration.underline
                                                : null,
                                            decorationColor: foreground,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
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
