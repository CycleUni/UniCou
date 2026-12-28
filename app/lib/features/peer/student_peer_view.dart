import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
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
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../attendance/check_in_page.dart' show onlineProvider;
import '../live/student_answer.dart' show answerRetryDelays;
import '../outbox/outbox.dart';
import 'peer_console.dart' show peerModeLabel;
import 'peer_models.dart';

/// A target I can rate: a group (inter) or a teammate (intra).
class _Target {
  const _Target({required this.key, required this.label, this.groupId, this.userId, this.own = false});
  final String key;
  final String label;
  final String? groupId;
  final String? userId;

  /// My own group (inter): shown, not ratable.
  final bool own;
}

/// The review being composed for one target.
class _Form {
  final Map<String, int> scores = {};
  final Map<String, TextEditingController> comments = {};

  TextEditingController comment(String criterionId) => comments.putIfAbsent(criterionId, TextEditingController.new);

  void dispose() {
    for (final c in comments.values) {
      c.dispose();
    }
  }
}

/// S-PEER-01/02 for one peer review: the groups open for rating (inter; never my own) or my teammates
/// (intra), a slider per criterion labeled with the teacher's score descriptions, a comment, "rated",
/// and revising when allowed. Students never see results (group peer-review history is not kept for students).
class StudentPeerView extends ConsumerStatefulWidget {
  const StudentPeerView({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<StudentPeerView> createState() => _StudentPeerViewState();
}

class _StudentPeerViewState extends ConsumerState<StudentPeerView> {
  /// REST copy: my group with teammates' names, and the activity once the DO lets go of it.
  Activity? _rest;
  bool _restFailed = false;
  final Map<String, _Form> _forms = {};

  /// Targets rated from this device (the live state adds those from my other devices).
  final Set<String> _rated = {};
  final Set<String> _editing = {};
  String? _selected;
  bool _busy = false;
  Object? _error;

  /// One key per review attempt, reused on every retry; a changed review gets a new one.
  String? _key;

  String get _aid => widget.activityId;

  @override
  void initState() {
    super.initState();
    _fetchRest();
  }

  @override
  void dispose() {
    for (final f in _forms.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _fetchRestIfMounted() {
    if (mounted) _fetchRest();
  }

  Future<void> _fetchRest() async {
    try {
      final a = await ref.read(activitiesRepositoryProvider).get(_aid);
      if (mounted) setState(() => _rest = a);
    } on Object {
      if (mounted) setState(() => _restFailed = true);
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    // Settled: the whole class hears it at once, so the read is spread.
    if (next == null && prev != null) spreadFetch(_fetchRestIfMounted);
    if (next != null && prev != null && next.runNo != prev.runNo) {
      // A new run: ratings still waiting for the old one are not sent into it.
      for (final e in ref.read(outboxProvider).values) {
        if (e.send.kind == SendKind.peer && e.send.peerActivityId == _aid) {
          unawaited(ref.read(outboxProvider.notifier).discard(e.send.targetId));
        }
      }
      setState(() {
        _rated.clear();
        _editing.clear();
        for (final f in _forms.values) {
          f.dispose();
        }
        _forms.clear();
      });
    }
  }

  _Form _form(String key) => _forms.putIfAbsent(key, _Form.new);

  void _changed(VoidCallback f) {
    setState(() {
      f();
      _key = null; // a different review is a different request (body hash)
      _error = null;
    });
    // What was waiting to be sent is no longer the rating on screen: it takes another press.
    final selected = _selected;
    if (selected != null) unawaited(ref.read(outboxProvider.notifier).discard('$_aid:$selected'));
  }

  Future<void> _submit(_Target t, List<PeerCriterion> criteria, int runNo) async {
    if (ref.read(outboxProvider)['$_aid:${t.key}']?.pending ?? false) {
      unawaited(ref.read(outboxProvider.notifier).flush());
      return;
    }
    final form = _form(t.key);
    final scores = [
      for (final c in criteria)
        PeerScore(
          criterionId: c.id ?? '',
          score: c.ratingEnabled ? form.scores[c.id] : null,
          comment: c.commentEnabled ? form.comment(c.id ?? '').text : null,
        ),
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    final key = _key ??= const Uuid().v7();
    try {
      // Written down first, then sent (D1): offline or unreachable, the rating waits in the outbox —
      // one entry per target — and goes out when the connection returns.
      final r = await ref
          .read(outboxProvider.notifier)
          .send(
            PendingSend(
              kind: SendKind.peer,
              targetId: '$_aid:${t.key}',
              courseId: widget.courseId,
              userId: switch (ref.read(authStateProvider)) {
                SignedIn(:final userId) => userId,
                _ => '',
              },
              key: key,
              runNo: runNo,
              peerActivityId: _aid,
              peerTargetGroupId: t.groupId,
              peerTargetUserId: t.userId,
              peerScores: scores,
              pressedAt: ref.read(liveProvider(widget.courseId)).serverNow(),
              savedAt: DateTime.now().millisecondsSinceEpoch,
              endsAt: ref.read(liveProvider(widget.courseId)).activities[_aid]?.endsAt,
            ),
            retryDelays: (ref.read(onlineProvider).value ?? true) ? answerRetryDelays : const [],
          );
      if (r == null || !mounted) return; // queued: the outbox notice above says it is waiting
      setState(() {
        _rated.add(t.key);
        _editing.remove(t.key);
        _key = null;
      });
    } on AppError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        if (e.code == 'live.errAlreadyAnswered') {
          _rated.add(t.key);
          _editing.remove(t.key);
          _key = null;
        }
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// `scores.{i}.*` field message (criteria are sent in order).
  String? _fieldError(AppLocalizations l10n, int i) {
    final e = _error;
    if (e is! AppError) return null;
    for (final f in e.fields.entries) {
      if (f.key.startsWith('scores.$i.')) return ErrorCodeMapper.field(l10n, f.value);
    }
    return null;
  }

  Widget _scoreInput(BuildContext context, int i, PeerCriterion c, _Form form, bool canEdit) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final score = form.scores[c.id];
    final description = score == null ? null : c.describe(score);
    void set(int v) => _changed(() => form.scores[c.id ?? ''] = v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(c.name, style: theme.textTheme.titleMedium)),
            if (c.ratingEnabled)
              Text(
                score == null ? l10n.peerNotScored : l10n.peerScoreOf(score, c.maxScore),
                key: ValueKey('peer-score-$i'),
                style: theme.textTheme.titleMedium?.copyWith(color: score == null ? theme.colorScheme.outline : theme.colorScheme.primary),
              ),
          ],
        ),
        if (c.ratingEnabled)
          c.maxScore <= 1
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: UChip(
                    key: ValueKey('peer-slider-$i'),
                    label: l10n.peerScoreOf(1, 1),
                    selected: score == 1,
                    onSelected: canEdit ? (_) => set(1) : null,
                  ),
                )
              // An untouched slider has no score yet: the score text above says so (USlider has no dimmed tint).
              : USlider(
                  key: ValueKey('peer-slider-$i'),
                  min: 1,
                  max: c.maxScore.toDouble(),
                  divisions: c.maxScore - 1,
                  value: (score ?? 1).toDouble(),
                  label: score == null ? l10n.peerNotScored : '$score',
                  onChanged: canEdit ? (v) => set(v.round()) : null,
                ),
        if (c.ratingEnabled && description != null) Text(description, key: ValueKey('peer-desc-$i'), style: theme.textTheme.bodyMedium),
        if (c.commentEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: UTextField(
              key: ValueKey('peer-comment-$i'),
              controller: form.comment(c.id ?? ''),
              enabled: canEdit,
              minLines: 1,
              maxLines: 4,
              maxLength: peerCommentMax,
              hint: l10n.peerCommentHint,
              boxed: true,
              onChanged: (_) => _changed(() {}),
            ),
          ),
        if (_fieldError(l10n, i) case final e?)
          Text(
            e,
            key: ValueKey('peer-field-error-$i'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    // A queued rating delivered in the background closes its form like an immediate send does.
    ref.listen<Map<String, OutboxEntry>>(outboxProvider, (prev, next) {
      final delivered = [
        for (final e in next.values)
          if (e.send.kind == SendKind.peer && e.send.peerActivityId == _aid && e.state == SendState.delivered)
            e.send.targetId.substring(_aid.length + 1),
      ];
      if (delivered.any(_editing.contains) && mounted) {
        setState(() {
          _editing.removeAll(delivered);
          _rated.addAll(delivered);
          _key = null;
        });
      }
    });
    final live = liveState.activities[_aid];
    final rest = _rest;
    if (live == null && rest == null) {
      return _restFailed
          ? EmptyView(
              key: const ValueKey('activity-ended'),
              icon: AppIcons.circleCheckBig,
              kind: EmptyKind.ended,
              message: l10n.liveEnded,
              hint: l10n.emptyEndedHint,
            )
          : const ULoading();
    }
    final me = switch (ref.watch(authStateProvider)) {
      SignedIn(:final userId) => userId,
      _ => '',
    };
    final livePeer = live?.peer == null ? null : LivePeer.fromJson(live!.peer!);
    final restPeer = rest?.peer;
    final mode = livePeer?.mode ?? restPeer?.mode ?? 'inter';
    final criteria = (livePeer?.criteria.isNotEmpty ?? false) ? livePeer!.criteria : (restPeer?.criteria ?? const <PeerCriterion>[]);
    final title = live?.title ?? rest!.title;
    final phase = live?.phase ?? rest!.status;
    final open = phase == 'open';
    final allowRevise = live?.allowRevise ?? rest!.allowRevise;
    final anonymous = live?.anonymous ?? rest!.anonymous;
    final endsAt = live?.endsAt ?? rest?.endsAt;
    final timeUp = endsAt != null && liveState.serverNow() > endsAt;
    // REST names my teammates; the snapshot has ids only (and nothing at all after `activity.opened`).
    final myGroup = (restPeer?.hasMyGroup ?? false) ? restPeer!.myGroup : livePeer?.myGroup;
    final groupKnown = (restPeer?.hasMyGroup ?? false) || (livePeer?.hasMyGroup ?? false);
    final noGroup = groupKnown && myGroup == null;
    final openTargets = livePeer?.targets ?? const <PeerTarget>[];
    final outbox = ref.watch(outboxProvider);
    final rated = {
      ..._rated,
      ...?livePeer?.reviewed,
      // A rating that arrived from the outbox after this page was left and returned to.
      for (final e in outbox.values)
        if (e.send.kind == SendKind.peer && e.send.peerActivityId == _aid && e.state == SendState.delivered)
          e.send.targetId.substring(_aid.length + 1),
    };

    final targets = <_Target>[
      if (mode == 'inter')
        for (final t in openTargets)
          _Target(key: peerGroupKey(t.groupId), label: t.groupName, groupId: t.groupId, own: t.groupId == myGroup?.id)
      else if (myGroup != null && openTargets.any((t) => t.groupId == myGroup.id))
        for (final m in myGroup.members)
          if (m.userId != me)
            _Target(key: peerUserKey(m.userId), label: m.displayName.isEmpty ? l10n.peerUnknownMember : m.displayName, userId: m.userId),
    ];
    final ratable = [
      for (final t in targets)
        if (!t.own) t,
    ];
    if (!ratable.any((t) => t.key == _selected)) {
      _selected = (ratable.where((t) => !rated.contains(t.key)).firstOrNull ?? ratable.firstOrNull)?.key;
    }
    final target = ratable.where((t) => t.key == _selected).firstOrNull;
    final online = ref.watch(onlineProvider).value ?? true;

    Widget? waiting;
    if (!open) {
      waiting = Column(
        children: [
          Text(
            settlingStatuses.contains(phase) || phase == 'closed' ? l10n.liveEnded : l10n.actStatusReady,
            key: const ValueKey('peer-ended'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(l10n.peerResultsTeacherOnly, key: const ValueKey('peer-results-hidden'), textAlign: TextAlign.center),
        ],
      );
    } else if (noGroup) {
      waiting = Text(l10n.err_live_errNoGroup, key: const ValueKey('peer-no-group'), textAlign: TextAlign.center);
    } else if (mode == 'intra' && myGroup != null && targets.isEmpty && openTargets.any((t) => t.groupId == myGroup.id)) {
      waiting = Text(l10n.peerNoTeammates, key: const ValueKey('peer-no-teammates'), textAlign: TextAlign.center);
    } else if (ratable.isEmpty) {
      waiting = Text(
        targets.any((t) => t.own) ? l10n.peerOwnGroupPresenting : l10n.peerWaitTargets,
        key: const ValueKey('peer-wait-targets'),
        textAlign: TextAlign.center,
        style: theme.textTheme.titleMedium,
      );
    }

    final done = target != null && rated.contains(target.key) && !_editing.contains(target.key);
    final mine = target == null ? null : outbox['$_aid:${target.key}'];
    final pending = mine?.pending ?? false;
    final sending = _busy || (mine?.onItsWay ?? false);
    final canEdit = open && !timeUp && target != null && !done && !_busy;
    final form = target == null ? null : _form(target.key);
    final complete = form != null && criteria.every((c) => !c.ratingEnabled || form.scores.containsKey(c.id));

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PaperTag(peerModeLabel(l10n, mode), key: const ValueKey('peer-mode-chip')),
                  if (myGroup != null) PaperTag(l10n.liveMyGroup(myGroup.name), key: const ValueKey('my-group'), icon: AppIcons.users),
                  if (anonymous) PaperTag(l10n.peerAnonymousNotice, key: const ValueKey('anonymous-notice'), icon: AppIcons.eyeOff),
                  if (open && endsAt != null)
                    Countdown(
                      key: ValueKey('cd-$endsAt'),
                      endsAt: endsAt,
                      offsetMs: liveState.offsetMs,
                      style: theme.textTheme.headlineSmall,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (open && targets.isNotEmpty) ...[
                Text(mode == 'intra' ? l10n.peerRateTeammates : l10n.peerRateGroups, style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in targets)
                      UChip(
                        key: ValueKey('peer-target-${t.key}'),
                        icon: rated.contains(t.key) ? AppIcons.circleCheck : null,
                        label: t.own ? l10n.peerOwnGroupLabel(t.label) : t.label,
                        selected: t.key == _selected,
                        onSelected: t.own || _busy
                            ? null
                            : (_) => setState(() {
                                _selected = t.key;
                                _error = null;
                                _key = null;
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              ?waiting,
              if (waiting == null && target != null && form != null) ...[
                Text(l10n.peerRating(target.label), key: const ValueKey('peer-rating-title'), style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                for (var i = 0; i < criteria.length; i++) ...[
                  if (i > 0) const SizedBox(height: 24),
                  _scoreInput(context, i, criteria[i], form, canEdit),
                ],
                const SizedBox(height: 12),
                if (done)
                  Text(
                    l10n.peerRated(target.label),
                    key: const ValueKey('peer-submitted'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary),
                  ),
                if (timeUp && !done) Text(l10n.err_live_errTimeUp, key: const ValueKey('time-up'), textAlign: TextAlign.center),
                ErrorBanner(error: _error),
                if (!done && !timeUp) ...[
                  if (!online) Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  SubmitButton(
                    key: const ValueKey('peer-submit'),
                    // On its way, or waiting in the outbox: then the button sends it now instead of queuing a second copy.
                    label: sending
                        ? l10n.outboxSending
                        : pending
                        ? l10n.outboxRetryNow
                        : _editing.contains(target.key)
                        ? l10n.liveSubmitRevision
                        : l10n.peerSubmit,
                    busy: sending,
                    // Offline still presses (D1): the rating queues and goes out when the connection returns.
                    onPressed: pending
                        ? () => unawaited(ref.read(outboxProvider.notifier).flush())
                        : complete
                        ? () => _submit(target, criteria, live?.runNo ?? rest?.runNo ?? 0)
                        : null,
                  ),
                  if (!complete)
                    Text(
                      l10n.peerScoreAll,
                      key: const ValueKey('peer-score-all'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  if (_editing.contains(target.key))
                    UButton.quiet(
                      key: const ValueKey('peer-cancel-revise'),
                      onPressed: _busy ? null : () => setState(() => _editing.remove(target.key)),
                      label: Text(l10n.cancel),
                    ),
                ] else if (done && open && !timeUp && allowRevise)
                  UButton.secondary(
                    key: const ValueKey('peer-revise'),
                    onPressed: () => setState(() => _editing.add(target.key)),
                    icon: AppIcons.pencil,
                    label: Text(l10n.liveRevise),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
