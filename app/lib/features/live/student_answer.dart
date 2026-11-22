import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../attendance/attendance_labels.dart' show clockTime;
import '../attendance/check_in_page.dart' show onlineProvider;
import '../attendance/live_banner.dart';
import 'vote_bars.dart';

/// Retry delays for network / 5xx failures, same Idempotency-Key every time (SDD §16.8).
const answerRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// Student "live" tab (S-LIVE-01): the question being played, pushed over the socket. Keeps showing the
/// last one after it ends so the student sees their answer and, once revealed, the result.
class StudentLivePage extends ConsumerStatefulWidget {
  const StudentLivePage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<StudentLivePage> createState() => _StudentLivePageState();
}

class _StudentLivePageState extends ConsumerState<StudentLivePage> {
  String? _last;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    String? current;
    for (final a in live.activities.values) {
      if (a.isOpen) {
        current = a.id;
        break;
      }
    }
    current ??= live.activities.containsKey(_last) ? _last : (live.activities.isEmpty ? _last : live.activities.keys.first);
    _last = current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(state: live),
        Expanded(
          child: current == null
              ? (live.synced
                    ? EmptyView(key: const ValueKey('no-open-activity'), icon: Icons.quiz_outlined, message: l10n.liveNoneOpen)
                    : const Center(child: CircularProgressIndicator()))
              : StudentActivityView(key: ValueKey('answer-$current'), courseId: widget.courseId, activityId: current),
        ),
      ],
    );
  }
}

/// S-LIVE-02～06 for one activity: single / multi / text, countdown, "answered", revise when allowed,
/// the anonymity notice and, after reveal, the key and the class distribution. Works from the live
/// state while the activity is played and from REST afterwards.
class StudentActivityView extends ConsumerStatefulWidget {
  const StudentActivityView({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<StudentActivityView> createState() => _StudentActivityViewState();
}

class _StudentActivityViewState extends ConsumerState<StudentActivityView> {
  final _text = TextEditingController();
  final Set<String> _chosen = {};

  /// REST copy, used once the DO no longer holds the activity.
  Activity? _rest;
  bool _restFailed = false;
  ActivityStats? _restStats;

  /// My accepted answer (from my-response or the last successful submit).
  MyAnswer? _mine;
  bool _editing = false;
  bool _busy = false;
  Object? _error;

  /// One key per answer attempt, reused on every retry; a changed answer gets a new one.
  String? _key;

  String get _aid => widget.activityId;
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    final live = ref.read(liveProvider(widget.courseId)).activities[_aid];
    if (live == null) _fetchRest();
    if (live == null || live.mine.isNotEmpty || live.revealed) _fetchMine();
    if (live?.revealed ?? false) _fetchStats();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _fetchRest() async {
    try {
      final a = await _repo.get(_aid);
      if (!mounted) return;
      setState(() => _rest = a);
      if (a.revealed) await _fetchStats();
    } on Object {
      if (mounted) setState(() => _restFailed = true);
    }
  }

  Future<void> _fetchMine() async {
    try {
      final rows = await _repo.myResponse(_aid);
      if (!mounted || rows.isEmpty) return;
      setState(() {
        _mine = rows.first;
        if (!_editing) _fill(rows.first.answer);
      });
    } on Object {
      // The "answered" flag from the live state still shows.
    }
  }

  Future<void> _fetchStats() async {
    try {
      final s = await _repo.stats(_aid);
      if (mounted) setState(() => _restStats = s);
    } on Object {
      // Distribution is optional.
    }
  }

  void _fill(Answer a) {
    _chosen
      ..clear()
      ..addAll(a.options);
    if (a.text != null) _text.text = a.text!;
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if (next == null) {
      if (prev != null) {
        _fetchRest();
        _fetchMine();
      }
      return;
    }
    if (next.revealed && !(prev?.revealed ?? false)) {
      _fetchMine(); // is_correct appears only after reveal
      _fetchStats();
    }
    if (prev != null && next.runNo != prev.runNo) {
      // Reset (T-LIVE-13): a new run starts unanswered.
      setState(() {
        _mine = null;
        _chosen.clear();
        _text.clear();
        _editing = false;
      });
    }
    final rev = next.mine.values.isEmpty ? null : next.mine.values.first;
    if (rev != null && (_mine == null || _mine!.rev < rev) && !_busy) _fetchMine(); // answered on another device
  }

  Future<void> _submit(ActivityItem item) async {
    final answer = item.type == 'text' ? Answer(text: _text.text.trim()) : Answer(options: _chosen.toList()..sort());
    setState(() {
      _busy = true;
      _error = null;
    });
    final key = _key ??= const Uuid().v7();
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          final r = await _repo.answer(_aid, itemId: item.id!, answer: answer, idempotencyKey: key);
          if (!mounted) return;
          setState(() {
            _mine = MyAnswer(itemId: item.id!, answer: answer, rev: r.rev, submittedAt: r.acceptedAt);
            _editing = false;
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
      setState(() => _error = e);
      if (e.code == 'live.errAlreadyAnswered') {
        _key = null;
        await _fetchMine();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changed(VoidCallback f) => setState(() {
    f();
    _key = null; // a different answer is a different request (body hash)
    _error = null;
  });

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
    final items = live != null ? [for (final i in live.items) ActivityItem.fromJson(i)] : rest!.items;
    final item = items.isEmpty ? null : items.first;
    if (item == null || item.id == null) return const SizedBox.shrink();
    final phase = live?.phase ?? rest!.status;
    final title = live?.title ?? rest!.title;
    final anonymous = live?.anonymous ?? rest!.anonymous;
    final allowRevise = live?.allowRevise ?? rest!.allowRevise;
    final revealed = live?.revealed ?? rest!.revealed;
    final endsAt = live?.endsAt ?? rest?.endsAt;
    final open = phase == 'open';
    final timeUp = endsAt != null && liveState.serverNow() > endsAt;
    final answered = _mine != null || (live?.mine.containsKey(item.id) ?? false);
    final canEdit = open && !timeUp && (!answered || _editing);
    final online = ref.watch(onlineProvider).value ?? true;
    final statsMap = live?.stats;
    final stats = statsMap != null ? ActivityStats.fromJson(statsMap) : _restStats;
    final itemStats = stats?.item(item.id);
    final mineOptions = _mine?.answer.options.toSet() ?? const <String>{};

    final textOk = item.type != 'text' || (_text.text.trim().isNotEmpty && _text.text.trim().runes.length <= (item.maxChars ?? 1000));
    final choiceOk = item.type == 'text' || (item.type == 'single' ? _chosen.length == 1 : _chosen.isNotEmpty);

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
                  Chip(label: Text(actTypeLabel(l10n, item.type))),
                  if (anonymous)
                    Chip(
                      key: const ValueKey('anonymous-notice'),
                      avatar: const Icon(Icons.visibility_off_outlined, size: 18),
                      label: Text(l10n.liveAnonymousNotice),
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
              Text(item.prompt, key: const ValueKey('answer-prompt'), style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              if (revealed && item.isChoice && itemStats != null)
                VoteBars(
                  options: item.options,
                  counts: itemStats.optionCounts,
                  answered: itemStats.answeredCount,
                  showCorrect: true,
                  mine: mineOptions,
                )
              else if (item.isChoice)
                for (var i = 0; i < item.options.length; i++)
                  _OptionTile(
                    key: ValueKey('option-$i'),
                    letter: optionLetter(i),
                    option: item.options[i],
                    multi: item.type == 'multi',
                    selected: _chosen.contains(item.options[i].id),
                    showCorrect: revealed,
                    onTap: canEdit && !_busy
                        ? () => _changed(() {
                            final id = item.options[i].id!;
                            if (item.type == 'single') {
                              _chosen
                                ..clear()
                                ..add(id);
                            } else if (!_chosen.remove(id)) {
                              _chosen.add(id);
                            }
                          })
                        : null,
                  )
              else
                TextField(
                  key: const ValueKey('answer-text'),
                  controller: _text,
                  enabled: canEdit && !_busy,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: item.maxChars ?? 1000,
                  decoration: InputDecoration(hintText: l10n.liveTextHint, border: const OutlineInputBorder()),
                  onChanged: (_) => _changed(() {}),
                ),
              const SizedBox(height: 12),
              if (revealed && _mine?.isCorrect != null)
                Text(
                  _mine!.isCorrect! ? l10n.liveCorrect : l10n.liveWrong,
                  key: ValueKey(_mine!.isCorrect! ? 'answer-correct' : 'answer-wrong'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(color: _mine!.isCorrect! ? Colors.green.shade700 : theme.colorScheme.error),
                ),
              if (answered && !_editing)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _mine?.submittedAt != null && _mine!.submittedAt > 0
                        ? l10n.liveAnsweredAt(clockTime(_mine!.submittedAt))
                        : l10n.liveAnswered,
                    key: const ValueKey('answered'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              if (!open)
                Text(
                  settlingStatuses.contains(phase) || phase == 'closed' ? l10n.liveEnded : actStatusLabel(l10n, phase),
                  key: const ValueKey('activity-closed'),
                  textAlign: TextAlign.center,
                )
              else if (timeUp && !answered)
                Text(l10n.err_live_errTimeUp, key: const ValueKey('time-up'), textAlign: TextAlign.center),
              ErrorBanner(error: _error),
              if (canEdit) ...[
                if (!online) Text(l10n.liveOfflineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                SubmitButton(
                  key: const ValueKey('submit-answer'),
                  label: _editing ? l10n.liveSubmitRevision : l10n.liveSubmit,
                  busy: _busy,
                  onPressed: online && textOk && choiceOk ? () => _submit(item) : null,
                ),
                if (_editing)
                  TextButton(
                    key: const ValueKey('cancel-revise'),
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _editing = false;
                            if (_mine != null) _fill(_mine!.answer);
                          }),
                    child: Text(l10n.cancel),
                  ),
              ] else if (answered && open && !timeUp && allowRevise)
                OutlinedButton.icon(
                  key: const ValueKey('revise-answer'),
                  onPressed: () => setState(() => _editing = true),
                  icon: const Icon(Icons.edit),
                  label: Text(l10n.liveRevise),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    super.key,
    required this.letter,
    required this.option,
    required this.multi,
    required this.selected,
    required this.showCorrect,
    required this.onTap,
  });
  final String letter;
  final ActivityOption option;
  final bool multi;
  final bool selected;
  final bool showCorrect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final correct = showCorrect && option.isCorrect == true;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: selected ? scheme.primaryContainer : null,
      child: ListTile(
        onTap: onTap,
        leading: Icon(
          multi
              ? (selected ? Icons.check_box : Icons.check_box_outline_blank)
              : (selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
          color: selected ? scheme.primary : null,
        ),
        title: Text('$letter. ${option.label}'),
        trailing: correct ? Icon(Icons.check_circle, color: Colors.green.shade600) : null,
      ),
    );
  }
}

/// Compact page for one activity from the student's list (`/courses/{cid}/activities/{aid}`).
class StudentActivityPage extends StatelessWidget {
  const StudentActivityPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(AppLocalizations.of(context).tabActivities)),
    body: StudentActivityView(courseId: courseId, activityId: activityId),
  );
}
