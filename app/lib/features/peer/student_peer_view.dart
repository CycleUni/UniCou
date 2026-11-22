import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../attendance/check_in_page.dart' show onlineProvider;
import '../live/student_answer.dart' show answerRetryDelays;
import 'peer_console.dart' show peerModeLabel;
import 'peer_models.dart';
import 'peer_repository.dart';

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
/// (intra), a slider per criterion labelled with the teacher's score descriptions, a comment, "rated",
/// and revising when allowed. Students never see results (分組互評的學生歷史紀錄不留底).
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

  Future<void> _fetchRest() async {
    try {
      final a = await ref.read(activitiesRepositoryProvider).get(_aid);
      if (mounted) setState(() => _rest = a);
    } on Object {
      if (mounted) setState(() => _restFailed = true);
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if (next == null && prev != null) _fetchRest();
    if (next != null && prev != null && next.runNo != prev.runNo) {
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

  void _changed(VoidCallback f) => setState(() {
    f();
    _key = null; // a different review is a different request (body hash)
    _error = null;
  });

  Future<void> _submit(_Target t, List<PeerCriterion> criteria) async {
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
    final repo = ref.read(peerRepositoryProvider);
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          await repo.review(_aid, targetGroupId: t.groupId, targetUserId: t.userId, scores: scores, idempotencyKey: key);
          if (!mounted) return;
          setState(() {
            _rated.add(t.key);
            _editing.remove(t.key);
            _key = null;
          });
          return;
        } on AppError catch (e) {
          final transient = e.isUnavailable || (e.status ?? 0) >= 500;
          if (!transient || attempt >= answerRetryDelays.length) rethrow;
          await Future<void>.delayed(answerRetryDelays[attempt]);
          if (!mounted) return;
        }
      }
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
                  child: ChoiceChip(
                    key: ValueKey('peer-slider-$i'),
                    label: Text(l10n.peerScoreOf(1, 1)),
                    selected: score == 1,
                    onSelected: canEdit ? (_) => set(1) : null,
                  ),
                )
              : Slider(
                  key: ValueKey('peer-slider-$i'),
                  min: 1,
                  max: c.maxScore.toDouble(),
                  divisions: c.maxScore - 1,
                  value: (score ?? 1).toDouble(),
                  label: score == null ? null : '$score',
                  // An untouched slider is dimmed: no score yet.
                  activeColor: score == null ? theme.colorScheme.outlineVariant : null,
                  onChanged: canEdit ? (v) => set(v.round()) : null,
                ),
        if (c.ratingEnabled && description != null) Text(description, key: ValueKey('peer-desc-$i'), style: theme.textTheme.bodyMedium),
        if (c.commentEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              key: ValueKey('peer-comment-$i'),
              controller: form.comment(c.id ?? ''),
              enabled: canEdit,
              minLines: 1,
              maxLines: 4,
              maxLength: peerCommentMax,
              decoration: InputDecoration(hintText: l10n.peerCommentHint, border: const OutlineInputBorder()),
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
    final live = liveState.activities[_aid];
    final rest = _rest;
    if (live == null && rest == null) {
      return _restFailed
          ? EmptyView(key: const ValueKey('activity-ended'), icon: Icons.task_alt, message: l10n.liveEnded)
          : const Center(child: CircularProgressIndicator());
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
    final rated = {..._rated, ...?livePeer?.reviewed};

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
                  Chip(key: const ValueKey('peer-mode-chip'), label: Text(peerModeLabel(l10n, mode))),
                  if (myGroup != null)
                    Chip(
                      key: const ValueKey('my-group'),
                      avatar: const Icon(Icons.groups_outlined, size: 18),
                      label: Text(l10n.liveMyGroup(myGroup.name)),
                    ),
                  if (anonymous)
                    Chip(
                      key: const ValueKey('anonymous-notice'),
                      avatar: const Icon(Icons.visibility_off_outlined, size: 18),
                      label: Text(l10n.peerAnonymousNotice),
                    ),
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
                      ChoiceChip(
                        key: ValueKey('peer-target-${t.key}'),
                        avatar: rated.contains(t.key) ? const Icon(Icons.check_circle, size: 18) : null,
                        label: Text(t.own ? l10n.peerOwnGroupLabel(t.label) : t.label),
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
                  if (i > 0) const Divider(height: 24),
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
                    label: _editing.contains(target.key) ? l10n.liveSubmitRevision : l10n.peerSubmit,
                    busy: _busy,
                    onPressed: online && complete ? () => _submit(target, criteria) : null,
                  ),
                  if (!complete)
                    Text(
                      l10n.peerScoreAll,
                      key: const ValueKey('peer-score-all'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  if (_editing.contains(target.key))
                    TextButton(
                      key: const ValueKey('peer-cancel-revise'),
                      onPressed: _busy ? null : () => setState(() => _editing.remove(target.key)),
                      child: Text(l10n.cancel),
                    ),
                ] else if (done && open && !timeUp && allowRevise)
                  OutlinedButton.icon(
                    key: const ValueKey('peer-revise'),
                    onPressed: () => setState(() => _editing.add(target.key)),
                    icon: const Icon(Icons.edit),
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
