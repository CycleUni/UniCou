import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/fold_split.dart';
import '../../core/platform/device_id.dart';
import '../../core/platform/location.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart';
import '../outbox/outbox.dart';
import '../outbox/outbox_notices.dart';
import '../seb/seb_lock.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'attendance_scan.dart';
import 'live_banner.dart';
import 'location_problem_text.dart';
import 'scan_camera.dart';
import 'scan_panel.dart';

/// Online unless connectivity_plus says otherwise. Offline presses still queue in the outbox (D1); the
/// server judges the check-in by when it arrives.
final onlineProvider = StreamProvider<bool>((ref) async* {
  yield true;
  yield* ref.watch(connectivityChangesProvider).map((r) => !r.contains(ConnectivityResult.none));
});

/// Retry delays for network / 5xx failures, same Idempotency-Key every time (SDD §16.8).
const checkInRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// A wrong or expired code: the digits are useless now (the code rotates), so the field empties for the next try.
const _codeInvalid = 'attendance.errCodeInvalid';

/// S-ATT-01/02: the open sheet, location (GPS mode), the code (when required), and the result.
class CheckInPage extends ConsumerWidget {
  const CheckInPage({super.key, required this.courseId, this.autoSheetId, this.linkCode, this.linkExpiresAt});
  final String courseId;

  /// The code carried by the projector's QR for [autoSheetId], and when the server stops taking it (SDD §22.51.2).
  final String? linkCode;
  final int? linkExpiresAt;

  /// Opened from a one-tap entry for this sheet: a sheet that needs no code checks in straight away.
  final String? autoSheetId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(courseId));
    // Settling sheets stay: the student's receipt must survive the teacher stopping attendance.
    final sheet = live.openOrSettlingAttendance;
    final history = UButton.quiet(
      key: const ValueKey('my-attendance'),
      onPressed: () => context.push('/courses/$courseId/attendance/mine'),
      icon: AppIcons.history,
      label: Text(l10n.myAttendance),
    );
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(courseId: courseId, state: live),
        // Kept above the sheet: it must still say what happened once the sheet is gone.
        OutboxNotices(courseId: courseId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
      ],
    );
    // White paper page: the course shows as text, not as a color wash. Beside the desktop navigation it is on the ground of the head
    // and every other page, not a white sheet between them.
    return ColoredBox(
      color: _onPaper(context) ? context.appColors.paper : context.appColors.card,
      child: SafeArea(
        top: false,
        child: OneSideOfFold(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: sheet == null
                    ? UHeadBody(
                        head: head,
                        slivers: [
                          UFillSliver(
                            child: live.synced
                                ? EmptyView(
                                    key: const ValueKey('no-open-attendance'),
                                    icon: AppIcons.calendarCheck,
                                    kind: EmptyKind.ended,
                                    message: l10n.attNoneOpen,
                                    // S-ATT-03: nothing to sign — the history is the useful thing here.
                                    action: UButton.secondary(
                                      key: const ValueKey('my-attendance'),
                                      onPressed: () => context.push('/courses/$courseId/attendance/mine'),
                                      icon: AppIcons.history,
                                      label: Text(l10n.myAttendance),
                                    ),
                                  )
                                : const ULoading(),
                          ),
                        ],
                      )
                    : _CheckInCard(
                        key: ValueKey('checkin-${sheet.id}'),
                        courseId: courseId,
                        head: head,
                        sheet: sheet,
                        offsetMs: live.offsetMs,
                        autoSubmit: autoSheetId == sheet.id,
                        linkCode: autoSheetId == sheet.id ? linkCode : null,
                        linkExpiresAt: linkExpiresAt,
                      ),
              ),
              if (sheet != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Center(child: history),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The check-in page as its own screen, for one-tap entry from Home (above the course shell).
class CheckInRoutePage extends StatelessWidget {
  const CheckInRoutePage({super.key, required this.courseId, this.autoSheetId, this.linkCode, this.linkExpiresAt});
  final String courseId;
  final String? autoSheetId;
  final String? linkCode;
  final int? linkExpiresAt;

  @override
  Widget build(BuildContext context) {
    final card = context.appColors.card;
    return UPage(
      topBar: UTopBar(backgroundColor: card),
      documentTitle: AppLocalizations.of(context).attCheckIn,
      backgroundColor: card,
      body: CheckInPage(courseId: courseId, autoSheetId: autoSheetId, linkCode: linkCode, linkExpiresAt: linkExpiresAt),
    );
  }
}

class _CheckInCard extends ConsumerStatefulWidget {
  const _CheckInCard({
    super.key,
    required this.courseId,
    required this.head,
    required this.sheet,
    required this.offsetMs,
    this.autoSubmit = false,
    this.linkCode,
    this.linkExpiresAt,
  });
  final String? linkCode;
  final int? linkExpiresAt;
  final String courseId;

  /// The page's notices; they scroll with the card.
  final Widget head;
  final LiveAttendance sheet;
  final int offsetMs;
  final bool autoSubmit;

  @override
  ConsumerState<_CheckInCard> createState() => _CheckInCardState();
}

class _CheckInCardState extends ConsumerState<_CheckInCard> {
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  final _cameraKey = GlobalKey();
  CheckInResult? _result;
  Object? _error;
  LocationProblem? _locationProblem;
  bool _busy = false;
  bool _locating = false;

  /// The link's code was already too old when it arrived (a slow load or sign-in): say so, type the new one.
  bool _linkExpired = false;

  /// Why the last in-app scan gave no code for this sheet, or why there is no camera; cleared by the next scan.
  String? _scanProblem;

  /// The camera is wanted: from the start on a phone or tablet, else from the button. It is on while [_scanning] too.
  bool _wantCamera = false;

  /// Without the camera the number pad is up on arrival.
  bool _typeFirst = true;

  /// The last QR handled: it is read again in every frame. And the one whose code the server refused.
  String? _lastScan;
  String? _refusedScan;

  /// One key (and the position it was sent with) per check-in attempt, reused on every retry so a resend
  /// can never record twice or mismatch its body hash.
  String? _key;
  GeoPoint? _position;

  @override
  void initState() {
    super.initState();
    _wantCamera = ref.read(attendanceCameraProvider).autoStart && !ref.read(cameraTroubleProvider);
    _typeFirst = !_wantCamera;
    _takeLink();
  }

  @override
  void didUpdateWidget(_CheckInCard old) {
    super.didUpdateWidget(old);
    // A scan with the phone's camera while this page is open changes only the link's query.
    if (widget.autoSubmit != old.autoSubmit || widget.linkCode != old.linkCode || widget.linkExpiresAt != old.linkExpiresAt) {
      _takeLink();
    }
  }

  /// One tap from Home, or one scan of the projector's QR: nothing to type, so that was the check-in.
  void _takeLink() {
    final s = widget.sheet;
    if (!widget.autoSubmit || _busy || !s.isOpen || _result != null || (s.mine?.checkedIn ?? false)) return;
    if (s.codeRequired) {
      final code = widget.linkCode;
      if (code == null || !RegExp('^\\d{$_digits}\$').hasMatch(code)) return;
      // What the last link or in-app scan said, or left in the field, no longer holds.
      _scanProblem = null;
      _error = null;
      _code.clear();
      // An expired code is not sent: it would only count against the student's failed tries.
      _linkExpired = DateTime.now().millisecondsSinceEpoch + widget.offsetMs >= (widget.linkExpiresAt ?? 0);
      if (_linkExpired) return;
      _code.text = code;
      // That was the scan.
      _wantCamera = false;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _submit();
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  int get _digits => ref.read(appConfigProvider).attCodeDigits;

  /// A full code sends itself; a shorter one clears the last wrong-code message once typing starts again.
  void _onCodeChanged() {
    final full = _code.text.length == _digits;
    setState(() {
      if (!full && _error is AppError && (_error! as AppError).code == _codeInvalid) _error = null;
    });
    if (full && !_busy) _submit();
  }

  /// Whether the camera is on: only while there is a rotating code to read and nothing in its way.
  bool _scanning(BuildContext context, {required bool done, required bool pending}) {
    final s = widget.sheet;
    if (!_wantCamera || _busy || done || pending || !s.isOpen || !s.codeRequired) return false;
    if (!ref.watch(attendanceCameraProvider).available) return false;
    // A paper is being written on this device (the router keeps this page away then; the camera stays off regardless).
    final auth = ref.watch(authStateProvider);
    if ((auth is SignedIn && auth.examSession != null) || ref.watch(sebLockProvider) != null) return false;
    // Covered by another page, or on a tab that is not shown.
    return TickerMode.valuesOf(context).enabled;
  }

  void _openCamera() {
    _codeFocus.unfocus();
    setState(() {
      _wantCamera = true;
      _lastScan = null;
      _linkExpired = false;
      _scanProblem = null;
    });
  }

  /// Back to typing.
  void _closeCamera([CameraProblem? problem]) {
    final l10n = AppLocalizations.of(context);
    if (problem != null) ref.read(cameraTroubleProvider.notifier).set(true);
    setState(() {
      _wantCamera = false;
      _scanProblem = switch (problem) {
        null => null,
        CameraProblem.denied => l10n.attCameraDenied,
        CameraProblem.busy => l10n.attCameraBusy,
        CameraProblem.unavailable => l10n.attCameraUnavailable,
      };
    });
    _codeFocus.requestFocus();
  }

  /// T-ATT-05: a QR in view; a code for this sheet fills the cells and sends itself, anything else says why not and
  /// the camera goes on.
  void _onScan(String raw) {
    if (_busy || raw == _lastScan) return;
    _lastScan = raw;
    final l10n = AppLocalizations.of(context);
    final r = parseAttendanceScan(raw, courseId: widget.courseId, sheetId: widget.sheet.id, digits: _digits);
    setState(() {
      _linkExpired = false;
      _scanProblem = switch (r) {
        ScannedOtherSheet() => l10n.attScanOtherSheet,
        ScannedNotCheckIn() => l10n.attScanNotCheckIn,
        // An expired or refused code is not sent: it would only count against the student's failed tries.
        ScannedCode(:final expiresAt) when DateTime.now().millisecondsSinceEpoch + widget.offsetMs >= expiresAt => l10n.qrCodeExpired,
        ScannedCode() when raw == _refusedScan => l10n.qrCodeExpired,
        ScannedCode() => null,
      };
    });
    if (r is ScannedCode && _scanProblem == null) {
      _code.text = r.code;
      _submit(scanned: raw);
    }
  }

  /// [scanned]: the QR the code came from.
  Future<void> _submit({String? scanned}) async {
    if (_busy) return;
    // Already pressed and waiting: that one goes, not a second request with a newer code.
    if (ref.read(outboxProvider)[widget.sheet.id]?.pending ?? false) {
      unawaited(ref.read(outboxProvider.notifier).flush());
      return;
    }
    final s = widget.sheet;
    // The code as it stood when sent; retries resend it even if the field changes meanwhile.
    final code = s.codeRequired ? _code.text.trim() : null;
    setState(() {
      _busy = true;
      // The camera is let go; after a failure the button opens it again.
      _wantCamera = false;
      _error = null;
      _locationProblem = null;
    });
    try {
      if (s.mode == 'gps' && _position == null) {
        setState(() => _locating = true);
        try {
          _position = await ref.read(locationServiceProvider).current();
        } finally {
          if (mounted) setState(() => _locating = false);
        }
      }
      final key = _key ??= const Uuid().v7();
      final userId = switch (ref.read(authStateProvider)) {
        SignedIn(:final userId) => userId,
        _ => '',
      };
      final now = DateTime.now().millisecondsSinceEpoch;
      final r = await ref
          .read(outboxProvider.notifier)
          .send(
            PendingSend(
              kind: SendKind.checkIn,
              targetId: s.id,
              courseId: widget.courseId,
              userId: userId,
              key: key,
              position: _position,
              deviceId: ref.read(deviceIdProvider),
              code: code,
              pressedAt: now + widget.offsetMs,
              savedAt: now,
              endsAt: s.closesAt,
            ),
            // Known offline: queue at once — the rotating code's short life is not spent on retry delays (D1).
            retryDelays: (ref.read(onlineProvider).value ?? true) ? checkInRetryDelays : const [],
          );
      // null: the server could not be reached; the notice above says it is still waiting.
      if (r is CheckInResult && mounted) _done(r);
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationProblem = e.problem);
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = e);
        // Wrong or expired: empty the cells and keep the keyboard up for the next code. Anything else keeps
        // the digits so the button can send them again.
        if (e is AppError && e.code == _codeInvalid) {
          _code.clear();
          _refusedScan = scanned;
          // Who scanned scans again: no keyboard over the button.
          if (scanned == null) _codeFocus.requestFocus();
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _done(CheckInResult r) {
    setState(() {
      _result = r;
      _key = null;
      _position = null;
    });
    ref
        .read(liveProvider(widget.courseId).notifier)
        .recordMyCheckIn(widget.sheet.id, MyCheckIn(status: r.status, checkedInAt: r.checkedInAt, gpsFlag: r.gpsFlag));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final s = widget.sheet;
    // A check-in that went through in the background.
    ref.listen<Object?>(outboxProvider.select((m) => m[s.id]?.receipt), (_, r) {
      if (r is CheckInResult) _done(r);
    });
    final online = ref.watch(onlineProvider).value ?? true;
    final pending = ref.watch(outboxProvider.select((m) => m[s.id]?.pending ?? false));
    final sending = ref.watch(outboxProvider.select((m) => m[s.id]?.onItsWay ?? false)) || _busy;
    final mine = _result == null
        ? s.mine
        : MyCheckIn(status: _result!.status, checkedInAt: _result!.checkedInAt, gpsFlag: _result!.gpsFlag);
    final done = mine?.checkedIn ?? false;
    final digits = ref.watch(appConfigProvider).attCodeDigits;
    final codeOk = !s.codeRequired || RegExp('^\\d{$digits}\$').hasMatch(_code.text);
    final open = s.isOpen;
    final camera = ref.watch(attendanceCameraProvider);
    final scanning = _scanning(context, done: done, pending: pending);
    final fieldError = ErrorCodeMapper.fieldError(l10n, _error, 'code');
    final courseTitle = ref.watch(courseProvider(widget.courseId)).value?.title;
    final sheetTitle = s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title;
    // The camera keeps running when it moves between the page and the upper half.
    Widget cameraPanel({double? height}) => ScanPanel(
      key: _cameraKey,
      open: camera.open,
      onCode: _onScan,
      onStarted: () => ref.read(cameraTroubleProvider.notifier).set(false),
      onProblem: _closeCamera,
      onClose: _closeCamera,
      height: height,
    );
    Widget page({required bool withCamera}) => UHeadBody(
      head: widget.head,
      slivers: [
        UFillSliver(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (courseTitle != null && courseTitle.isNotEmpty)
                      Text(courseTitle, style: theme.textTheme.labelLarge?.copyWith(color: c.muted, letterSpacing: 0.5)),
                    const SizedBox(height: 2),
                    // Side by side; under each other when they do not fit.
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 10,
                      children: [
                        Text(l10n.attCheckIn, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            sheetTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (done)
                      _Result(mine: mine!)
                    else if (!open)
                      _Panel(
                        child: Row(
                          children: [
                            Icon(AppIcons.lockKeyhole, color: c.muted),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                l10n.err_attendance_errClosed,
                                key: const ValueKey('attendance-closed'),
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      if (withCamera) ...[cameraPanel(), const SizedBox(height: 12)],
                      _StatusPanel(sheet: s, offsetMs: widget.offsetMs),
                      const SizedBox(height: 20),
                      if (s.codeRequired) ...[
                        if (_linkExpired)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              l10n.qrCodeExpired,
                              key: const ValueKey('qr-code-expired'),
                              style: TextStyle(color: c.onCautionContainer),
                            ),
                          ),
                        // The field carries the label for screen readers.
                        ExcludeSemantics(
                          child: Text(l10n.attCode, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 4),
                        _CodeBoxes(
                          controller: _code,
                          focusNode: _codeFocus,
                          length: digits,
                          locked: _busy,
                          // The camera reads it: no keyboard over the picture until the cells are tapped.
                          autofocus: _typeFirst,
                          onChanged: _onCodeChanged,
                        ),
                        if (camera.available && !scanning) ...[
                          const SizedBox(height: 12),
                          UButton.secondary(
                            key: const ValueKey('att-scan'),
                            onPressed: _busy || pending ? null : _openCamera,
                            icon: AppIcons.scanQrCode,
                            label: Text(l10n.attScanButton),
                          ),
                        ],
                        if (_scanProblem != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _scanProblem!,
                                key: const ValueKey('att-scan-problem'),
                                style: TextStyle(color: c.onCautionContainer),
                              ),
                            ),
                          ),
                        if (fieldError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              children: [
                                Icon(AppIcons.circleAlert, size: 18, color: c.danger),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(fieldError, style: TextStyle(color: c.danger)),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 20),
                      ],
                      if (s.mode == 'gps')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            children: [
                              Icon(AppIcons.mapPin, size: 18, color: c.info),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(l10n.attGpsNotice, style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft)),
                              ),
                            ],
                          ),
                        ),
                      if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
                      ErrorBanner(error: _error),
                      if (!online)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            l10n.offlineNotice,
                            key: const ValueKey('offline'),
                            style: TextStyle(color: c.danger),
                          ),
                        ),
                      const SizedBox(height: 4),
                      UWidePrimary(
                        alignment: AlignmentDirectional.centerStart,
                        child: SizedBox(
                          height: 52,
                          child: SubmitButton(
                            key: const ValueKey('check-in'),
                            // On its way, or waiting in the outbox: then the button sends it now instead of queuing a second copy.
                            label: _locating
                                ? l10n.attLocating
                                : sending
                                ? l10n.outboxSending
                                : pending
                                ? l10n.outboxRetryNow
                                : l10n.attCheckIn,
                            busy: sending,
                            // Offline still presses (D1): the check-in queues and goes out when the connection returns.
                            onPressed: pending
                                ? () => unawaited(ref.read(outboxProvider.notifier).flush())
                                : codeOk
                                ? _submit
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
    // Standing half open on a table: the picture fills the upper half, the code and the button lie on the lower one.
    return FoldSplit(
      axis: Axis.vertical,
      enabled: scanning,
      builder: (context, _, cut) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cut != null)
            SizedBox(
              key: const ValueKey('check-in-upper-half'),
              height: cut.first + cut.gap,
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, cut.gap),
                child: LayoutBuilder(
                  // The line and the button under the picture take their own height first; large text scrolls.
                  builder: (context, half) => SingleChildScrollView(
                    child: cameraPanel(height: math.max(120, half.maxHeight - MediaQuery.textScalerOf(context).scale(72) - 24)),
                  ),
                ),
              ),
            ),
          Expanded(
            key: const ValueKey('check-in-page'),
            child: page(withCamera: scanning && cut == null),
          ),
        ],
      ),
    );
  }
}

bool _onPaper(BuildContext context) => WindowSize.of(context) == WindowSize.large;

/// Rounded paper surface the page's blocks sit on.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _onPaper(context) ? c.card : c.paper,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(AppRadius.dialog),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }
}

/// The open sheet at a glance: live tag and on-time deadline, a large countdown, and the time-left bar.
///
/// The countdown runs to what the student has to make: the end of "on time", and once that is past, the end of the
/// sheet. The bar is green while still on time and amber once only "late" is left, with a notch where one turns into the
/// other. A sheet that counts nobody as late has a single countdown to its end.
class _StatusPanel extends StatefulWidget {
  const _StatusPanel({required this.sheet, required this.offsetMs});
  final LiveAttendance sheet;
  final int offsetMs;

  @override
  State<_StatusPanel> createState() => _StatusPanelState();
}

class _StatusPanelState extends State<_StatusPanel> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final sheet = widget.sheet;
    final now = DateTime.now().millisecondsSinceEpoch + widget.offsetMs;
    final hasLate = sheet.onTimeUntil < sheet.closesAt;
    // On time up to and including the deadline, as the server counts it.
    final late = hasLate && now > sheet.onTimeUntil;
    final total = sheet.closesAt - sheet.openedAt;
    double share(int ms) => total > 0 ? (ms / total).clamp(0.0, 1.0) : 0;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Side by side; under each other when large text leaves no room.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              _LiveTag(endsAt: sheet.closesAt, offsetMs: widget.offsetMs),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.clock, size: 16, color: c.muted),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      l10n.attOnTimeUntil(clockTime(math.min(sheet.onTimeUntil, sheet.closesAt))),
                      style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Countdown(
                endsAt: hasLate && !late ? sheet.onTimeUntil : sheet.closesAt,
                offsetMs: widget.offsetMs,
                style: AppTypography.numeralStyle(52, c.ink, height: 1.1),
              ),
            ),
          ),
          // Read out when it changes: from then on a check-in counts as late.
          Semantics(
            liveRegion: true,
            child: Text(
              !hasLate
                  ? l10n.attTimeLeft
                  : late
                  ? l10n.attLateTimeLeft
                  : l10n.attOnTimeLeft,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: late ? c.onCautionContainer : c.inkSoft),
            ),
          ),
          const SizedBox(height: 12),
          UProgressBar(
            key: const ValueKey('remaining-line'),
            value: share(sheet.closesAt - now),
            mark: hasLate ? share(sheet.closesAt - sheet.onTimeUntil) : null,
            height: 6,
            color: late ? c.caution : c.success,
          ),
          if (hasLate) ...[
            const SizedBox(height: 4),
            // The bar runs down from its end: the on-time part goes first, "late" is what is left.
            Wrap(
              key: const ValueKey('remaining-parts'),
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(l10n.attLate, style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
                Text(l10n.attOnTime, style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The live attendance tag: a small brick pill with a dot.
class _LiveTag extends StatelessWidget {
  const _LiveTag({required this.endsAt, required this.offsetMs});
  final int endsAt;
  final int offsetMs;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final l10n = AppLocalizations.of(context);
    // A tag is a label, not content: never selectable, never I-beam.
    return SelectionContainer.disabled(
      child: DecoratedBox(
        decoration: BoxDecoration(color: c.brick.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: c.brick, shape: BoxShape.circle),
                child: const SizedBox(width: 8, height: 8),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  l10n.attLiveTag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(color: c.brick),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One underlined digit cell per code digit (serif numerals, 2px underline: accent on the cell being typed,
/// ink on the rest) over an invisible text field that does the real input. It takes focus on arrival (unless
/// the camera is on) so the number pad is up at once. Cells grow with the text size and shrink a digit to fit, never clip it.
class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({
    required this.controller,
    required this.focusNode,
    required this.length,
    required this.locked,
    required this.autofocus,
    required this.onChanged,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final int length;

  /// While a code is being sent: the field keeps focus (and the keyboard) but ignores edits.
  final bool locked;
  final bool autofocus;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = controller.text;
    final style = AppTypography.numeralStyle(40, c.ink, height: 1.2);
    return Stack(
      children: [
        // What was typed is the field's value; the cells only draw it.
        ExcludeSemantics(
          child: Row(
            children: [
              for (var i = 0; i < length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: ConstrainedBox(
                    key: ValueKey('code-cell-$i'),
                    constraints: const BoxConstraints(minHeight: 64),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: i == text.length ? c.accent : c.ink, width: 2)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            // Cells only draw the overlay field's value; excluded from selection so drags belong to that field.
                            child: SelectionContainer.disabled(child: Text(i < text.length ? text[i] : ' ', style: style)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        // The real input lies over the cells, unpainted (no text, cursor or underline of its own): taps and
        // the keyboard reach it, screen readers still find it, and the cells above show what was typed.
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            alwaysIncludeSemantics: true,
            child: Semantics(
              label: l10n.attCode,
              hint: l10n.attCodeEnterHint(length),
              child: UTextField(
                key: const ValueKey('attend-code'),
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                dense: true,
                showCounter: false,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(length),
                  if (locked) TextInputFormatter.withFunction((old, _) => old),
                ],
                onChanged: (_) => onChanged(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.mine});
  final MyCheckIn mine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final suspicious = mine.gpsFlag == 'out_of_range' || mine.gpsFlag == 'low_accuracy';
    // The stamp animates itself (200ms, skipped when the system disables animations).
    return CustomPaint(
      key: const ValueKey('check-in-result'),
      foregroundPainter: _DashedBorderPainter(color: c.lineStrong, strokeWidth: context.ruleWidth),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StampMark(l10n.attStampChar, size: 92, subtitle: mine.checkedInAt == null ? null : clockTime(mine.checkedInAt!)),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attStatusLabel(l10n, mine.status),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: switch (mine.status) {
                            'on_time' => c.success,
                            'late' => c.caution,
                            'absent' => c.danger,
                            _ => c.ink,
                          },
                        ),
                      ),
                      if (mine.checkedInAt != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.attCheckedInAt(clockTime(mine.checkedInAt!)),
                          style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (suspicious) ...[
              const SizedBox(height: 14),
              Row(
                key: const ValueKey('gps-pending'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(AppIcons.info, size: 18, color: c.caution),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(l10n.attSubmittedTeacherWillCheck, style: TextStyle(color: c.onCautionContainer)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A 1px dashed rectangle (4 on, 3 off), the "stamp here" frame.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.strokeWidth});
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    final rect = Rect.fromLTWH(strokeWidth / 2, strokeWidth / 2, size.width - strokeWidth, size.height - strokeWidth);
    final path = Path()..addRect(rect);
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
        d += 7;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.strokeWidth != strokeWidth;
}
