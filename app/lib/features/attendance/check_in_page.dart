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
import '../../core/layout/fold_split.dart';
import '../../core/platform/device_id.dart';
import '../../core/platform/location.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/class_time.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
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
    final notices = [
      LiveBanner(courseId: courseId, state: live),
      // Kept above the sheet: it must still say what happened once the sheet is gone.
      OutboxNotices(courseId: courseId, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0)),
    ];
    if (sheet != null) {
      return OneSideOfFold(
        child: _CheckInCard(
          key: ValueKey('checkin-${sheet.id}'),
          courseId: courseId,
          sheet: sheet,
          offsetMs: live.offsetMs,
          autoSubmit: autoSheetId == sheet.id,
          linkCode: autoSheetId == sheet.id ? linkCode : null,
          linkExpiresAt: linkExpiresAt,
          notices: notices,
        ),
      );
    }
    return UHeadBody(
      head: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: notices),
      body: ColoredBox(
        color: context.appColors.paper,
        child: OneSideOfFold(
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
      ),
    );
  }
}

/// The check-in page as its own screen, for one-tap entry from Home (above the course shell).
class CheckInRoutePage extends ConsumerWidget {
  const CheckInRoutePage({super.key, required this.courseId, this.autoSheetId, this.linkCode, this.linkExpiresAt});
  final String courseId;
  final String? autoSheetId;
  final String? linkCode;
  final int? linkExpiresAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(liveProvider(courseId).select((s) => s.openOrSettlingAttendance != null));
    final page = CheckInPage(courseId: courseId, autoSheetId: autoSheetId, linkCode: linkCode, linkExpiresAt: linkExpiresAt);
    return ClassTime(
      on: open,
      child: UPage(
        topBar: open ? null : const UTopBar(),
        documentTitle: AppLocalizations.of(context).attCheckIn,
        body: open
            ? ClassFocus(
                name: AppLocalizations.of(context).attCheckIn,
                onBack: () => context.canPop() ? context.pop() : context.go(Routes.home),
                child: page,
              )
            : page,
      ),
    );
  }
}

class _CheckInCard extends ConsumerStatefulWidget {
  const _CheckInCard({
    super.key,
    required this.courseId,
    required this.sheet,
    required this.offsetMs,
    this.notices = const [],
    this.autoSubmit = false,
    this.linkCode,
    this.linkExpiresAt,
  });

  /// What went wrong with the connection or with an earlier send.
  final List<Widget> notices;
  final String? linkCode;
  final int? linkExpiresAt;
  final String courseId;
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
    final roster = s.roster ?? 0;
    final present = math.max(s.present ?? 0, done ? 1 : 0);
    final userId = switch (ref.watch(authStateProvider)) {
      SignedIn(:final userId) => userId,
      _ => '',
    };
    final links = ClassLinks(
      links: [
        (
          key: const ValueKey('my-attendance'),
          label: l10n.myAttendance,
          onPressed: () => context.push('/courses/${widget.courseId}/attendance/mine'),
        ),
      ],
    );
    ClassPage page({required List<Widget> children, required Widget foot}) => ClassPage(
      links: links,
      name: courseTitle ?? '',
      state: Text(open ? l10n.attLiveTag : l10n.attPhaseClosed),
      notices: widget.notices,
      foot: foot,
      children: children,
    );
    final toClass = ClassButton.outline(
      key: const ValueKey('back-to-class'),
      label: l10n.attBackToClass,
      onPressed: () => context.go('/courses/${widget.courseId}/live'),
    );
    List<Widget> classHere() => [
      if (roster > 0) ...[
        const ClassGap(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.textSide),
          child: ClassDots.field(
            key: const ValueKey('class-dots'),
            total: roster,
            filled: present,
            seed: s.id,
            me: done ? MyDot.counted : MyDot.waiting,
            mySeed: userId,
          ),
        ),
        ClassLine(
          done ? l10n.attHereCounted(present) : l10n.attHereWaiting(present),
          key: const ValueKey('class-here'),
          center: true,
          top: 20,
        ),
        const SizedBox(height: 16),
      ],
    ];
    if (done) {
      return page(
        children: [
          _Result(mine: mine!),
          ...classHere(),
        ],
        foot: toClass,
      );
    }
    if (!open) {
      return page(
        children: [
          ClassTitle(l10n.attEnded, size: 36),
          Semantics(liveRegion: true, child: ClassLine(l10n.err_attendance_errClosed, key: const ValueKey('attendance-closed'), top: 8)),
        ],
        foot: toClass,
      );
    }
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
    Widget note(String text, {required Key key, Color? color}) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(
          text,
          key: key,
          textAlign: TextAlign.center,
          style: ClassLine.style(context).copyWith(color: color ?? c.onCautionContainer),
        ),
      ),
    );
    final code = !s.codeRequired
        ? const <Widget>[]
        : [
            SizedBox(height: scanning ? 16 : 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.side),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CodeField(
                    controller: _code,
                    focusNode: _codeFocus,
                    length: digits,
                    locked: _busy,
                    // The camera reads it: no keyboard over the picture until the cells are tapped.
                    autofocus: _typeFirst,
                    onChanged: _onCodeChanged,
                  ),
                  if (_linkExpired) note(l10n.qrCodeExpired, key: const ValueKey('qr-code-expired')),
                  if (_scanProblem != null) note(_scanProblem!, key: const ValueKey('att-scan-problem')),
                  if (fieldError != null) note(fieldError, key: const ValueKey('att-code-error'), color: c.danger),
                  if (camera.available && !scanning) ...[
                    const SizedBox(height: 20),
                    ClassButton.outline(
                      key: const ValueKey('att-scan'),
                      label: l10n.attScanButton,
                      onPressed: _busy || pending ? null : _openCamera,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ];
    Widget body({required bool withCamera}) => page(
      children: [
        // With the camera on there is no room to spare.
        if (withCamera)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.side),
            child: cameraPanel(),
          )
        else
          ClassTitle(l10n.attHere, size: 36),
        _TimeLeft(sheet: s, offsetMs: widget.offsetMs),
        if (s.codeRequired) ...code else ...classHere(),
      ],
      foot: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.mode == 'gps')
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(l10n.attGpsNotice, textAlign: TextAlign.center, style: ClassLine.style(context)),
            ),
          if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
          ErrorBanner(error: _error),
          if (!online)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                l10n.offlineNotice,
                key: const ValueKey('offline'),
                textAlign: TextAlign.center,
                style: ClassLine.style(context).copyWith(color: c.danger),
              ),
            ),
          // Typing the code takes the middle of the page: the class goes to one line above the button.
          if (s.codeRequired && roster > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 0, ClassMetrics.lineEnd),
              child: Semantics(
                label: l10n.attInOf(present, roster),
                child: ClassDots.line(key: const ValueKey('class-dots'), total: roster, filled: present, seed: s.id),
              ),
            ),
          ClassButton(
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
        ],
      ),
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
            child: body(withCamera: scanning && cut == null),
          ),
        ],
      ),
    );
  }
}

/// How long there is, in one line: until it counts as late, then until the sheet closes. A sheet that counts nobody as late
/// has only its end.
class _TimeLeft extends StatefulWidget {
  const _TimeLeft({required this.sheet, required this.offsetMs});
  final LiveAttendance sheet;
  final int offsetMs;

  @override
  State<_TimeLeft> createState() => _TimeLeftState();
}

class _TimeLeftState extends State<_TimeLeft> {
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
    final sheet = widget.sheet;
    final now = DateTime.now().millisecondsSinceEpoch + widget.offsetMs;
    final hasLate = sheet.onTimeUntil < sheet.closesAt;
    // On time up to and including the deadline, as the server counts it.
    final late = hasLate && now > sheet.onTimeUntil;
    final left = Countdown.short((hasLate && !late ? sheet.onTimeUntil : sheet.closesAt) - now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(ClassMetrics.textSide, ClassMetrics.lineTop, ClassMetrics.textSide, 0),
      child: Wrap(
        spacing: 16,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SelectionContainer.disabled(
            child: Text(
              hasLate && !late ? l10n.attLateIn(left) : l10n.attEndsIn(left),
              key: const ValueKey('countdown'),
              style: ClassLine.style(context, strong: true),
            ),
          ),
          // Read out when it changes: from then on a check-in counts as late.
          if (hasLate)
            Semantics(
              liveRegion: true,
              child: Text(
                late ? l10n.attLateNow : l10n.attOnTimeBefore(hourMinute(sheet.onTimeUntil)),
                key: const ValueKey('on-time'),
                style: ClassLine.style(context).copyWith(fontSize: 15),
              ),
            ),
        ],
      ),
    );
  }
}

/// The code as dots to fill ([ClassCode]) over an invisible text field that does the real input. It takes focus on arrival
/// (unless the camera is on) so the number pad is up at once.
class _CodeField extends StatelessWidget {
  const _CodeField({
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
    return Stack(
      children: [
        // What was typed is the field's value; the cells only draw it.
        ExcludeSemantics(
          child: ClassCode(text: controller.text, length: length),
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

/// In: the word itself, when, and as what.
class _Result extends StatelessWidget {
  const _Result({required this.mine});
  final MyCheckIn mine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = attStatusLabel(l10n, mine.status);
    final here = mine.status == 'on_time' || mine.status == 'late';
    final at = mine.checkedInAt;
    final suspicious = mine.gpsFlag == 'out_of_range' || mine.gpsFlag == 'low_accuracy';
    return Semantics(
      key: const ValueKey('check-in-result'),
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClassTitle(here ? l10n.attArrived : status, size: 36),
          if (here) ClassLine(at == null ? status : l10n.attArrivedAt(hourMinute(at), status), strong: true, top: ClassMetrics.lineTop),
          if (suspicious) ClassLine(l10n.attSubmittedTeacherWillCheck, key: const ValueKey('gps-pending'), top: 8),
        ],
      ),
    );
  }
}
