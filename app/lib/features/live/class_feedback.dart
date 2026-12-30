import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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

/// How the share of one [choice] moved, minute by minute: its name and change, one line, and when it began.
class FeedbackTrend extends StatelessWidget {
  const FeedbackTrend({super.key, required this.feedback, required this.serverNow, this.choice = 'lost', this.big = false});
  final LiveFeedback feedback;
  final int serverNow;
  final String choice;

  /// Projector: larger, and as high as there is room.
  final bool big;

  static const _maxMinutes = 60;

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

  /// The share of [choice] (0–1) in each minute since the first answer; null in a minute without answers.
  static List<double?> shares(LiveFeedback f, int serverNow, String choice) => [
    for (final col in columns(f, serverNow, _maxMinutes))
      switch (feedbackChoices.fold<int>(0, (a, k) => a + (col[k] ?? 0))) {
        0 => null,
        final total => (col[choice] ?? 0) / total,
      },
  ].skipWhile((v) => v == null).toList();

  /// Whether there are answers in at least two minutes.
  static bool compares(LiveFeedback f, int serverNow) => shares(f, serverNow, 'lost').nonNulls.take(2).length == 2;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final values = shares(feedback, serverNow, choice);
    if (values.isEmpty) return const SizedBox.shrink();
    final from = values.first;
    final to = values.last;
    final small = (big ? text.titleMedium : text.bodySmall)?.copyWith(color: c.muted);
    final chart = ExcludeSemantics(
      child: CustomPaint(painter: _TrendPainter(values, feedbackColor(c, choice), c.rule, big ? 4 : 2), size: Size.infinite),
    );
    return Column(
      key: const ValueKey('feedback-trend'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: Text(l10n.feedbackTrendOf(feedbackLabel(l10n, choice)), style: small)),
            if (from != null && to != null) ...[
              const SizedBox(width: 8),
              Text(
                l10n.feedbackTrendChange((from * 100).round(), (to * 100).round()),
                key: const ValueKey('feedback-trend-change'),
                style: (big ? text.titleLarge : text.titleSmall)?.numerals.copyWith(color: c.ink),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        if (big) Expanded(child: chart) else SizedBox(height: 48, child: chart),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(l10n.homeRelMinutes(values.length - 1), style: small),
            Text(l10n.feedbackTrendNow, style: small),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.values, this.color, this.baseline, this.stroke);
  final List<double?> values;
  final Color color;
  final Color baseline;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), Paint()..color = baseline);
    // The dot at the end stays inside, at 0% and at 100%.
    final dot = stroke * 2;
    final step = values.length < 2 ? 0.0 : (size.width - 2 * dot) / (values.length - 1);
    Offset at(int i) => Offset(dot + i * step, dot + (size.height - 2 * dot) * (1 - values[i]!));
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final ground = Paint()..color = color.withValues(alpha: 0.1);
    // A minute without answers is a gap, not 0%.
    for (var i = 0; i < values.length; i++) {
      if (values[i] == null) continue;
      final first = i;
      final path = Path()..moveTo(at(i).dx, at(i).dy);
      while (i + 1 < values.length && values[i + 1] != null) {
        i++;
        path.lineTo(at(i).dx, at(i).dy);
      }
      if (i == first) {
        canvas.drawCircle(at(i), stroke, Paint()..color = color);
        continue;
      }
      canvas
        ..drawPath(
          Path.from(path)
            ..lineTo(at(i).dx, size.height)
            ..lineTo(at(first).dx, size.height)
            ..close(),
          ground,
        )
        ..drawPath(path, line);
    }
    if (values.isNotEmpty && values.last != null) canvas.drawCircle(at(values.length - 1), dot, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrendPainter old) => !listEquals(old.values, values) || old.color != color || old.baseline != baseline;
}

/// Choice rows: icon, label, count and share, with a thin bar (console and projector).
class FeedbackRows extends StatelessWidget {
  const FeedbackRows({super.key, required this.feedback, this.big = false, this.selected, this.onSelect});
  final LiveFeedback feedback;
  final bool big;

  /// The choice whose line is shown below, and picking another; without [onSelect] the rows only show.
  final String? selected;
  final ValueChanged<String>? onSelect;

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
            _row(
              context,
              choice,
              Row(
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

  Widget _row(BuildContext context, String choice, Widget row) {
    final key = ValueKey('feedback-row-$choice');
    if (big) {
      return Padding(key: key, padding: const EdgeInsets.symmetric(vertical: 10), child: row);
    }
    Widget face(Set<WidgetState> states) {
      final c = context.appColors;
      final ground = onSelect != null && choice == selected ? c.accentSoft : null;
      return Container(
        constraints: BoxConstraints(minHeight: context.ui.minTarget),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: states.contains(WidgetState.pressed) ? uPressedGround(ground ?? c.card, c.ink) : ground,
          borderRadius: BorderRadius.circular(AppRadius.button),
        ),
        child: Center(heightFactor: 1, child: row),
      );
    }

    // The same height before there is a line to pick, so that nothing jumps when it appears.
    if (onSelect == null) return KeyedSubtree(key: key, child: face(const {}));
    return UTappable(key: key, onTap: () => onSelect!(choice), selected: choice == selected, builder: (_, states) => face(states));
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

/// Starts collecting feedback from the class page. The strip shows at once; a refusal puts it back and says why.
Future<void> openFeedback(BuildContext context, WidgetRef ref, String courseId) async {
  final live = ref.read(liveProvider(courseId).notifier);
  final repo = ref.read(feedbackRepositoryProvider);
  final state = ref.read(liveProvider(courseId));
  final toast = UToaster.of(context);
  final l10n = AppLocalizations.of(context);
  live.replaceFeedback(state.feedback.copyWith(open: true, openedAt: state.serverNow(), clearCounts: true));
  try {
    live.recordFeedback(await repo.setOpen(courseId, open: true));
  } on Object catch (e) {
    live.replaceFeedback(state.feedback);
    toast.show(ErrorCodeMapper.text(l10n, e));
  }
}

/// What the teacher sees of the feedback and does with it: the shares, the trend, projecting, closing and starting over.
class FeedbackPanel extends ConsumerStatefulWidget {
  const FeedbackPanel({super.key, required this.courseId, this.onLeave});
  final String courseId;

  /// Before going to the projector page.
  final VoidCallback? onLeave;

  @override
  ConsumerState<FeedbackPanel> createState() => _FeedbackPanelState();
}

class _FeedbackPanelState extends ConsumerState<FeedbackPanel> {
  bool _busy = false;

  /// Whose line is shown: first the one that says whether to explain again.
  String _choice = 'lost';

  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The line grows by a point each minute even without votes.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Optimistic feedback switch / reset: flip at once, confirm from the response, roll back
  /// with a toast on failure.
  Future<void> _run(Future<LiveFeedback> Function(FeedbackRepository r) call, LiveFeedback flipped) async {
    if (_busy) return;
    final live = ref.read(liveProvider(widget.courseId).notifier);
    final prev = ref.read(liveProvider(widget.courseId)).feedback;
    setState(() => _busy = true);
    live.replaceFeedback(flipped);
    try {
      final f = await call(ref.read(feedbackRepositoryProvider));
      live.recordFeedback(f);
    } on Object catch (e) {
      live.replaceFeedback(prev);
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    final f = live.feedback;
    final cid = widget.courseId;
    final location = '/courses/$cid/live/feedback';
    // Without two minutes to compare there is no line, and nothing to pick.
    final compares = FeedbackTrend.compares(f, live.serverNow());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.feedbackResponders(f.responders),
          key: const ValueKey('feedback-responders'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.appColors.muted),
        ),
        const SizedBox(height: 4),
        FeedbackRows(feedback: f, selected: _choice, onSelect: compares ? (choice) => setState(() => _choice = choice) : null),
        if (compares) ...[const SizedBox(height: 8), FeedbackTrend(feedback: f, serverNow: live.serverNow(), choice: _choice)],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton.secondary(
              key: const ValueKey('feedback-projector'),
              onPressed: () {
                final router = GoRouter.of(context);
                widget.onLeave?.call();
                router.push(location);
              },
              icon: AppIcons.presentation,
              label: Text(l10n.liveProjectShort),
            ),
            if (!ref.watch(courseArchivedProvider(cid))) ...[
              UButton.secondary(
                key: const ValueKey('feedback-off'),
                onPressed: _busy ? null : () => _run((r) => r.setOpen(cid, open: false), f.copyWith(open: false)),
                icon: AppIcons.circleStop,
                label: Text(l10n.feedbackTurnOff),
              ),
              UButton.quiet(
                key: const ValueKey('feedback-reset'),
                onPressed: _busy ? null : _reset,
                icon: AppIcons.rotateCcw,
                label: Text(l10n.feedbackReset),
              ),
            ],
            if (ref.watch(projectorWindowAvailableProvider))
              ProjectorWindowButton(key: const ValueKey('feedback-projector-window'), location: location),
          ],
        ),
      ],
    );
  }

  /// Starting over drops every vote so far: ask first.
  Future<void> _reset() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.feedbackReset,
      message: l10n.feedbackResetConfirm,
      confirmLabel: l10n.feedbackReset,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final f = ref.read(liveProvider(widget.courseId)).feedback;
    await _run((r) => r.reset(widget.courseId), f.copyWith(clearCounts: true));
  }
}

/// [FeedbackPanel] over the class page of a narrow window. It goes when feedback is switched off, here or on another device.
Future<void> showFeedbackSheet(BuildContext context, String courseId) => showUSheet<void>(
  context: context,
  builder: (_) => _FeedbackSheet(courseId: courseId),
);

class _FeedbackSheet extends ConsumerWidget {
  const _FeedbackSheet({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ModalRoute.of(context);
    void close() {
      if (route == null || !route.isActive) return;
      // The question about starting over can stand above it.
      route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
    }

    ref.listen(liveProvider(courseId).select((s) => s.feedback.open), (_, open) {
      if (!open) close();
    });
    return SingleChildScrollView(
      key: const ValueKey('feedback-sheet'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(AppLocalizations.of(context).feedbackTitle, style: Theme.of(context).textTheme.titleMedium)),
              UCloseButton(onPressed: close),
            ],
          ),
          FeedbackPanel(courseId: courseId, onLeave: close),
        ],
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
                    child: FeedbackTrend.compares(f, live.serverNow())
                        ? FeedbackTrend(feedback: f, serverNow: live.serverNow(), big: true)
                        : const SizedBox.shrink(),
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
