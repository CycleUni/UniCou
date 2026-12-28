import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'pulse.dart';

/// Class feedback (T-FBK-03, S-FBK-02, D-17; SDD §22.18): `PUT /courses/{cid}/live-feedback[/mine]`, reset.
class FeedbackRepository {
  FeedbackRepository(this._api);
  final ApiClient _api;

  Future<LiveFeedback> setOpen(String cid, {required bool open}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/live-feedback', data: {'open': open});
    return LiveFeedback.fromJson(res.data!);
  });

  Future<LiveFeedback> reset(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/live-feedback/reset', data: const <String, Object?>{});
    return LiveFeedback.fromJson(res.data!);
  });

  /// [choice] null withdraws the student's current choice.
  Future<LiveFeedback> vote(String cid, String? choice) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/live-feedback/mine', data: {'choice': choice});
    return LiveFeedback.fromJson(res.data!);
  });
}

final feedbackRepositoryProvider = Provider<FeedbackRepository>((ref) => FeedbackRepository(ref.watch(apiClientProvider)));

String feedbackLabel(AppLocalizations l10n, String choice) => switch (choice) {
  'ok' => l10n.feedbackOk,
  'lost' => l10n.feedbackLost,
  'fast' => l10n.feedbackFast,
  _ => l10n.feedbackSlow,
};

IconData feedbackIcon(String choice) => switch (choice) {
  'ok' => AppIcons.smile,
  'lost' => AppIcons.frown,
  'fast' => AppIcons.rabbit,
  _ => AppIcons.snail,
};

Color feedbackColor(AppColors c, String choice) => switch (choice) {
  'ok' => c.success,
  'lost' => c.danger,
  'fast' => c.warning,
  _ => c.info,
};

/// The same choices as small text. [feedbackColor] is an icon and bar color (3:1); at label size on the
/// tinted selected ground, success and warning fall below 4.5:1, so the text takes the on-container ink
/// of each choice, which holds 4.5:1 on its soft ground and on the card.
Color feedbackTextColor(AppColors c, String choice) => switch (choice) {
  'ok' => c.onSuccessContainer,
  'lost' => c.onDangerContainer,
  'fast' => c.onWarningContainer,
  _ => c.onInfoContainer,
};

void _showError(BuildContext context, Object e) => showToast(context, ErrorCodeMapper.describe(context, e));

// ── student ──────────────────────────────────────────

/// S-FBK-02: four one-tap choices while the teacher has feedback on. Tapping the highlighted one again
/// withdraws it; a choice fades out when it expires on the server.
class StudentFeedbackBar extends ConsumerStatefulWidget {
  const StudentFeedbackBar({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<StudentFeedbackBar> createState() => _StudentFeedbackBarState();
}

class _StudentFeedbackBarState extends ConsumerState<StudentFeedbackBar> {
  Timer? _expiry;
  bool _busy = false;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  /// Rebuild when the own choice expires, so it stops looking selected.
  void _armExpiry(LiveState live) {
    _expiry?.cancel();
    final at = live.feedback.mineExpiresAt;
    if (at == null) return;
    final ms = at - live.serverNow();
    if (ms > 0) _expiry = Timer(Duration(milliseconds: ms + 50), () => mounted ? setState(() {}) : null);
  }

  Future<void> _tap(String choice, String? mine) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final f = await ref.read(feedbackRepositoryProvider).vote(widget.courseId, choice == mine ? null : choice);
      ref.read(liveProvider(widget.courseId).notifier).recordFeedback(f);
    } on Object catch (e) {
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveProvider(widget.courseId));
    if (!live.feedback.open) return const SizedBox.shrink();
    _armExpiry(live);
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final mine = live.feedback.mineAt(live.serverNow());
    return DecoratedBox(
      key: const ValueKey('feedback-bar'),
      decoration: BoxDecoration(
        color: c.card,
        border: Border(
          top: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              for (final choice in feedbackChoices)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: UTappable(
                      key: ValueKey('feedback-$choice'),
                      selected: choice == mine,
                      semanticLabel: feedbackLabel(l10n, choice),
                      onTap: _busy ? null : () => _tap(choice, mine),
                      builder: (context, states) {
                        final on = choice == mine;
                        final tone = feedbackColor(c, choice);
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: on ? tone.withValues(alpha: 0.14) : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: on ? tone : c.line, width: on ? 1.5 : context.ui.lineWidth),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(feedbackIcon(choice), size: 22, color: on ? tone : c.inkSoft),
                              const SizedBox(height: 2),
                              Text(
                                feedbackLabel(l10n, choice),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(color: on ? feedbackTextColor(c, choice) : c.ink),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── charts ───────────────────────────────────────────

/// One horizontal bar split by choice share (empty: a hairline track).
class FeedbackShareBar extends StatelessWidget {
  const FeedbackShareBar({super.key, required this.feedback, this.height = 10});
  final LiveFeedback feedback;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: feedback.responders == 0
            ? ColoredBox(color: c.line)
            : Row(
                children: [
                  for (final choice in feedbackChoices)
                    if (feedback.count(choice) > 0)
                      Expanded(
                        flex: feedback.count(choice),
                        child: ColoredBox(color: feedbackColor(c, choice)),
                      ),
                ],
              ),
      ),
    );
  }
}

/// Per-minute stacked shares from [LiveFeedback.openedAt] to now (gaps carry the last minute forward).
class FeedbackTrend extends StatelessWidget {
  const FeedbackTrend({super.key, required this.feedback, required this.serverNow, this.height = 48, this.maxMinutes = 60});
  final LiveFeedback feedback;
  final int serverNow;
  final double height;
  final int maxMinutes;

  /// Minute columns (oldest first): the counts in force during each minute.
  static List<Map<String, int>> columns(LiveFeedback f, int serverNow, int maxMinutes) {
    const minute = 60000;
    if (f.trend.isEmpty) return const [];
    final start = (f.openedAt ?? f.trend.first.at) ~/ minute * minute;
    final end = serverNow ~/ minute * minute;
    final first = end - (maxMinutes - 1) * minute;
    final out = <Map<String, int>>[];
    Map<String, int> cur = const {};
    var i = 0;
    for (var t = start; t <= end; t += minute) {
      while (i < f.trend.length && f.trend[i].at <= t) {
        cur = f.trend[i].counts;
        i++;
      }
      if (t >= first) out.add(cur);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final cols = columns(feedback, serverNow, maxMinutes);
    return SizedBox(
      key: const ValueKey('feedback-trend'),
      height: height,
      child: CustomPaint(
        painter: _TrendPainter(cols, {for (final k in feedbackChoices) k: feedbackColor(c, k)}, c.line),
        size: Size.infinite,
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.cols, this.colors, this.baseline);
  final List<Map<String, int>> cols;
  final Map<String, Color> colors;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), Paint()..color = baseline);
    if (cols.isEmpty) return;
    final slot = size.width / cols.length;
    final w = (slot * 0.7).clamp(1.0, 14.0);
    for (var i = 0; i < cols.length; i++) {
      final col = cols[i];
      final total = feedbackChoices.fold<int>(0, (a, k) => a + (col[k] ?? 0));
      if (total == 0) continue;
      var y = size.height;
      final x = i * slot + (slot - w) / 2;
      for (final k in feedbackChoices) {
        final h = size.height * (col[k] ?? 0) / total;
        if (h <= 0) continue;
        canvas.drawRect(Rect.fromLTWH(x, y - h, w, h), Paint()..color = colors[k]!);
        y -= h;
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.cols != cols;
}

/// Choice rows: icon, label, count and share, with a thin bar (console and projector).
class FeedbackRows extends StatelessWidget {
  const FeedbackRows({super.key, required this.feedback, this.big = false});
  final LiveFeedback feedback;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final labelStyle = big ? theme.textTheme.headlineSmall : theme.textTheme.bodyMedium;
    final valueStyle = (big ? theme.textTheme.headlineSmall : theme.textTheme.bodyMedium)?.numerals.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: c.inkSoft,
    );
    // As wide as the longest label, up to a third of the row: a fixed width cut English words in two.
    var widest = big ? 160.0 : 64.0;
    for (final choice in feedbackChoices) {
      final painter = TextPainter(
        text: TextSpan(text: feedbackLabel(l10n, choice), style: labelStyle),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      widest = math.max(widest, painter.width.ceilToDouble());
      painter.dispose();
    }
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          for (final choice in feedbackChoices)
            Padding(
              key: ValueKey('feedback-row-$choice'),
              padding: EdgeInsets.symmetric(vertical: big ? 10 : 4),
              child: Row(
                children: [
                  Icon(feedbackIcon(choice), size: big ? 36 : 18, color: feedbackColor(c, choice)),
                  SizedBox(width: big ? 16 : 8),
                  SizedBox(
                    width: math.min(widest, math.max(box.maxWidth / 3, big ? 160 : 64)),
                    child: Text(feedbackLabel(l10n, choice), style: labelStyle),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressTrack(
                        value: feedback.responders == 0 ? 0 : feedback.count(choice) / feedback.responders,
                        color: feedbackColor(c, choice),
                        // As on the other projector bars: `line` is pure white there and an empty bar would look full.
                        track: big ? c.rule.withValues(alpha: 0.6) : c.line,
                        height: big ? 16 : 6,
                      ),
                    ),
                  ),
                  SizedBox(width: big ? 16 : 8),
                  SizedBox(
                    width: big ? 180 : 72,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: Text(l10n.feedbackShare(feedback.count(choice), feedback.share(choice)), style: valueStyle),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A plain filled track (no animation, no semantics of its own).
class LinearProgressTrack extends StatelessWidget {
  const LinearProgressTrack({super.key, required this.value, required this.color, required this.track, this.height = 6});
  final double value;
  final Color color;
  final Color track;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: track),
        FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: value.clamp(0.0, 1.0),
          child: ColoredBox(color: color),
        ),
      ],
    ),
  );
}

// ── staff console ────────────────────────────────────

/// T-FBK-03 in the live console: the switch; when on, the shares, the trend, reset and the projector. The 30-second
/// pulse (SDD §22.57) has its button here and its result right below.
class FeedbackStrip extends ConsumerStatefulWidget {
  const FeedbackStrip({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<FeedbackStrip> createState() => _FeedbackStripState();
}

class _FeedbackStripState extends ConsumerState<FeedbackStrip> {
  /// Busy per switch (`feedback`, `pulse`), never one lock for both.
  final Set<String> _busy = {};
  bool _expanded = true;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The trend grows by a column each minute even without votes.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _startPulse() async {
    if (_busy.contains('pulse')) return;
    final live = ref.read(liveProvider(widget.courseId).notifier);
    final prev = ref.read(liveProvider(widget.courseId)).pulse;
    setState(() => _busy.add('pulse'));
    // Optimistic: the 30-second countdown starts at once; the response confirms round / end,
    // a failure restores the previous pulse with a toast.
    live.recordPulse(
      prev.copyWith(round: prev.round + 1, endsAt: ref.read(liveProvider(widget.courseId)).serverNow() + 30000, responders: 0),
    );
    try {
      final p = await ref.read(pulseRepositoryProvider).start(widget.courseId);
      live.recordPulse(p);
    } on Object catch (e) {
      live.recordPulse(prev);
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove('pulse'));
    }
  }

  /// Optimistic feedback switch / reset: flip at once, confirm from the response, roll back
  /// with a toast on failure.
  Future<void> _run(Future<LiveFeedback> Function(FeedbackRepository r) call, LiveFeedback flipped) async {
    if (_busy.contains('feedback')) return;
    final live = ref.read(liveProvider(widget.courseId).notifier);
    final prev = ref.read(liveProvider(widget.courseId)).feedback;
    setState(() => _busy.add('feedback'));
    live.replaceFeedback(flipped);
    try {
      final f = await call(ref.read(feedbackRepositoryProvider));
      live.recordFeedback(f);
    } on Object catch (e) {
      live.replaceFeedback(prev);
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove('feedback'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    final f = live.feedback;
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    if (archived && !f.open) return const SizedBox.shrink();
    final cid = widget.courseId;
    return DecoratedBox(
      key: const ValueKey('feedback-strip'),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(AppIcons.messageCircleHeart, size: 18, color: c.inkSoft),
                const SizedBox(width: 8),
                if (f.open) ...[
                  Text(l10n.feedbackTitle, style: theme.textTheme.titleSmall),
                  const SizedBox(width: 12),
                  Expanded(
                    child: UTappable(
                      key: const ValueKey('feedback-expand'),
                      onTap: () => setState(() => _expanded = !_expanded),
                      builder: (context, _) {
                        final count = Text(
                          l10n.feedbackResponders(f.responders),
                          key: const ValueKey('feedback-responders'),
                          style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
                        );
                        return LayoutBuilder(
                          // A phone has little room: the count alone, or neither (the shares below say the same).
                          builder: (context, box) => box.maxWidth < 64
                              ? _IfFits(child: count)
                              : Row(
                                  children: [
                                    Expanded(child: FeedbackShareBar(feedback: f)),
                                    const SizedBox(width: 8),
                                    count,
                                  ],
                                ),
                        );
                      },
                    ),
                  ),
                ] else
                  Expanded(child: Text(l10n.feedbackTitle, style: theme.textTheme.titleSmall)),
                if (!archived && live.pulse.endsAt == null)
                  UButton.quiet(
                    key: const ValueKey('pulse-start'),
                    onPressed: _busy.contains('pulse') ? null : _startPulse,
                    label: Text(l10n.pulseButton),
                  ),
                if (f.open) ...[
                  UIconButton(
                    key: const ValueKey('feedback-projector'),
                    tooltip: l10n.liveProjector,
                    icon: AppIcons.presentation,
                    onPressed: () => context.push('/courses/$cid/live/feedback'),
                  ),
                  if (ref.watch(projectorWindowAvailableProvider))
                    ProjectorWindowButton(
                      key: const ValueKey('feedback-projector-window'),
                      location: '/courses/$cid/live/feedback',
                      iconOnly: true,
                    ),
                  UMenuButton<String>(
                    key: const ValueKey('feedback-menu'),
                    items: [
                      UMenuItem(value: 'off', label: l10n.feedbackTurnOff, icon: AppIcons.x),
                      UMenuItem(value: 'reset', label: l10n.feedbackReset, icon: AppIcons.rotateCcw, destructive: true),
                    ],
                    onSelected: (v) async {
                      if (_busy.contains('feedback')) return;
                      if (v == 'reset') {
                        // Starting over drops every vote so far: ask first.
                        final ok = await confirm(
                          context,
                          title: l10n.feedbackReset,
                          message: l10n.feedbackResetConfirm,
                          confirmLabel: l10n.feedbackReset,
                          destructive: true,
                        );
                        if (!ok || !mounted) return;
                      }
                      await _run(
                        (r) => v == 'reset' ? r.reset(cid) : r.setOpen(cid, open: false),
                        v == 'reset' ? f.copyWith(clearCounts: true) : f.copyWith(open: false),
                      );
                    },
                  ),
                ] else
                  USwitch(
                    key: const ValueKey('feedback-switch'),
                    value: false,
                    semanticLabel: l10n.feedbackTitle,
                    onChanged: _busy.contains('feedback')
                        ? null
                        : (_) => _run(
                            (r) => r.setOpen(cid, open: true),
                            f.copyWith(open: true, openedAt: live.serverNow(), clearCounts: true),
                          ),
                  ),
              ],
            ),
            PulsePanel(courseId: cid),
            if (f.open && _expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FeedbackRows(feedback: f),
                    const SizedBox(height: 8),
                    FeedbackTrend(feedback: f, serverNow: live.serverNow(), height: 36),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── projector ────────────────────────────────────────

/// T-FBK-03 projector: big shares and the trend; nothing identifies anyone.
class FeedbackProjectorPage extends ConsumerStatefulWidget {
  const FeedbackProjectorPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<FeedbackProjectorPage> createState() => _FeedbackProjectorPageState();
}

class _FeedbackProjectorPageState extends ConsumerState<FeedbackProjectorPage> {
  LiveController? _live;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.enterProjector();
    });
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _live?.leaveProjector();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    final f = live.feedback;
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final c = context.appColors;
          return ProjectorShell(
            courseId: widget.courseId,
            trailing: Text(
              f.open ? l10n.feedbackResponders(f.responders) : l10n.actStatusClosed,
              key: const ValueKey('projector-feedback-responders'),
              style: theme.textTheme.titleLarge?.copyWith(color: f.open ? c.muted : c.brick),
            ),
            // The title and the rows scale down together when the screen is short (never more than ~60% of the
            // height); the trend takes what is left.
            child: LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ProjectorFit(
                    maxHeight: box.maxHeight * 0.62,
                    minWidth: 640,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 16),
                        Semantics(
                          header: true,
                          child: Text(l10n.feedbackTitle, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 24),
                        FeedbackRows(feedback: f, big: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: FeedbackTrend(feedback: f, serverNow: live.serverNow(), height: double.infinity),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Its child at full size, or nothing where that is too wide.
class _IfFits extends StatelessWidget {
  const _IfFits({required this.child});

  final Text child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: child.data, style: DefaultTextStyle.of(context).style.merge(child.style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final fits = painter.width <= box.maxWidth;
      painter.dispose();
      return fits ? child : const SizedBox.shrink();
    },
  );
}
