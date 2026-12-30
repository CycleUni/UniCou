import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/item_sections.dart';
import '../activities/media_image.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';

/// `/questions/{id}/practice` (SDD §22.74): one question at a time with the answer right after each. Everything happens
/// on this device; the results go to the server once, when the round ends or the page is left.
class PracticePage extends ConsumerStatefulWidget {
  const PracticePage({super.key, required this.setId, this.onlyWrong = false, this.shuffle = false, this.parts = const {}});
  final String setId;
  final bool onlyWrong;
  final bool shuffle;

  /// Only these parts, by their place among [setParts]; empty = all.
  final Set<int> parts;

  @override
  ConsumerState<PracticePage> createState() => _PracticePageState();
}

enum _Saving { none, busy, done, failed }

class _PracticePageState extends ConsumerState<PracticePage> {
  // Taken now: the last results are also sent while the page goes away.
  late final QuestionSetsRepository _repo = ref.read(questionSetsRepositoryProvider);
  late QuestionSetNotifier _set;
  late final DateTime Function() _clock = ref.read(clockProvider);
  late UToaster _toast;
  late AppLocalizations _l10n;

  /// Every question of the set, and the ones of this round; null until the set is read.
  List<SetItem> _all = const [];
  List<SetItem>? _round;

  /// The results as the server has them, with the finished rounds on top.
  SetProgress _progress = const {};

  /// This round's scored answers by question id.
  final _outcomes = <String, bool>{};

  /// Finished rounds whose results are not on the server yet.
  final _rounds = <PracticeRound>[];

  /// Asking only questions answered wrong before.
  late bool _onlyWrong = widget.onlyWrong;

  /// Results not on the server yet.
  bool _unsent = false;
  _Saving _saving = _Saving.none;
  int _index = 0;
  bool _finished = false;

  final _picked = <String>{};
  final _text = TextEditingController();
  bool _answered = false;

  @override
  void initState() {
    super.initState();
    _repo;
    _clock;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _toast = UToaster.of(context);
    _l10n = AppLocalizations.of(context);
  }

  @override
  void dispose() {
    _text.dispose();
    if (_unsent && _saving != _Saving.busy) unawaited(_sendInBackground(_merge()));
    super.dispose();
  }

  SetProgress _merge() {
    if (_outcomes.isEmpty) return _progress;
    final at = _clock().millisecondsSinceEpoch;
    _progress = mergeProgress(_progress, _outcomes, items: _all, at: at);
    _rounds.add(
      PracticeRound(
        id: const Uuid().v4(),
        at: at,
        scored: _outcomes.length,
        right: _outcomes.values.where((v) => v).length,
        onlyWrong: _onlyWrong,
      ),
    );
    _outcomes.clear();
    return _progress;
  }

  /// The page is gone: a failure offers one more try in a toast, with the newest results by then (each send
  /// replaces all of them).
  Future<void> _sendInBackground(SetProgress progress) async {
    final (repo, set, toast, l10n, id, rounds) = (_repo, _set, _toast, _l10n, widget.setId, _rounds);
    // Not while the page is being taken down.
    await Future<void>.value();
    set.showProgress(progress, rounds);
    try {
      await repo.saveProgress(id, progress, rounds);
    } on Object catch (e) {
      toast.showError(
        l10n,
        e,
        message: l10n.qsetSaveFailed,
        actionLabel: l10n.retry,
        onAction: () => unawaited(_sendInBackground(_set.progress ?? progress)),
      );
    }
  }

  Future<void> _send() async {
    if (_saving == _Saving.busy) return;
    final progress = _merge();
    setState(() => _saving = _Saving.busy);
    _set.showProgress(progress, _rounds);
    try {
      await _repo.saveProgress(widget.setId, progress, _rounds);
      _unsent = false;
      _rounds.clear();
      if (mounted) setState(() => _saving = _Saving.done);
    } on Object {
      if (mounted) {
        setState(() => _saving = _Saving.failed);
      } else {
        // Left while it was on its way.
        _toast.show(
          _l10n.qsetSaveFailed,
          kind: UToastKind.error,
          actionLabel: _l10n.retry,
          onAction: () => unawaited(_sendInBackground(_set.progress ?? progress)),
        );
      }
    }
  }

  List<SetItem> _ordered(List<SetItem> items) => widget.shuffle ? ([...items]..shuffle()) : items;

  /// The questions asked for, part by part.
  List<SetItem> _chosen(QuestionSet s) {
    final chosen = [
      for (final (i, p) in setParts(s.items).indexed)
        if (widget.parts.isEmpty || widget.parts.contains(i)) ...p.items,
    ];
    return widget.onlyWrong
        ? [
            for (final i in chosen)
              if (s.progress[i.id]?.lastCorrect == false) i,
          ]
        : chosen;
  }

  int _right = 0;
  int _scored = 0;
  List<SetItem> _missed = const [];

  void _finish() {
    if (_finished) return;
    setState(() {
      _finished = true;
      _scored = _outcomes.length;
      _right = _outcomes.values.where((v) => v).length;
      _missed = [
        for (final i in _round!)
          if (_outcomes[i.id] == false) i,
      ];
    });
    if (_unsent) unawaited(_send());
  }

  void _again() => setState(() {
    _round = _ordered(_missed);
    _onlyWrong = true;
    _finished = false;
    _saving = _Saving.none;
    _index = 0;
    _clearAnswer();
  });

  void _clearAnswer() {
    _picked.clear();
    _text.clear();
    _answered = false;
  }

  void _next() {
    if (_index + 1 >= _round!.length) return _finish();
    setState(() {
      _index++;
      _clearAnswer();
    });
  }

  void _record(SetItem q, bool right) {
    _outcomes[q.id] = right;
    _unsent = true;
  }

  void _check(SetItem q) => setState(() {
    _answered = true;
    final right = q.isText ? q.checkText(_text.text) : q.checkOptions(_picked);
    if (right != null) _record(q, right);
  });

  void _back() => context.canPop() ? context.pop() : context.go(Routes.questionSet(widget.setId));

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final loaded = ref.watch(questionSetProvider(widget.setId));
    final s = loaded.value;
    if (_round == null && s != null) {
      // Read with the questions: loading the set again makes a new one.
      _set = ref.read(questionSetProvider(widget.setId).notifier);
      _all = s.items;
      _progress = s.progress;
      _round = _ordered(_chosen(s));
    }
    final round = _round;
    return UPage(
      largeTitle: false,
      leading: UBackButton(onPressed: _back),
      title: Text(s?.meta.title ?? l10n.qsetPractice),
      body: round == null
          ? (loaded.hasError
                ? ErrorView(
                    error: loaded.error!,
                    describe: ErrorCodeMapper.describe,
                    onRetry: () => ref.invalidate(questionSetProvider(widget.setId)),
                  )
                : const ULoading())
          : round.isEmpty
          ? EmptyView(
              kind: EmptyKind.ended,
              message: widget.onlyWrong && _all.isNotEmpty ? l10n.qsetNoneMissed : l10n.qsetEmptyItems,
              action: UButton(onPressed: _back, label: Text(l10n.qsetBackToSet)),
            )
          : ListView(
              // A new question starts at the top.
              key: ValueKey(_finished ? 'qprac-result' : 'qprac-$_index'),
              padding: const EdgeInsets.all(16).clearOfBottom(context),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: _finished ? _result(l10n) : _question(l10n, round),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _question(AppLocalizations l10n, List<SetItem> round) {
    final text = Theme.of(context).textTheme;
    final q = round[_index];
    final right = _outcomes[q.id];
    final canCheck = q.isText ? _text.text.trim().isNotEmpty : _picked.isNotEmpty;
    // A text answer with no accepted answers is judged by the person before going on.
    final selfAssess = _answered && q.isText && right == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.qsetProgress(_index + 1, round.length), key: const ValueKey('qprac-progress'), style: text.bodySmall),
        const SizedBox(height: 8),
        if (q.part case final part?) PartHeading(part, key: const ValueKey('qprac-part')),
        MathText(q.prompt, style: text.titleMedium),
        if (q.mediaFileId case final f?) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: MediaImage(key: const ValueKey('qprac-media'), fileId: f, label: l10n.actPromptImage),
          ),
        ],
        const SizedBox(height: 12),
        if (q.isText)
          UTextField(
            key: const ValueKey('qprac-text'),
            controller: _text,
            readOnly: _answered,
            boxed: true,
            label: l10n.qsetYourAnswer,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (!_answered && canCheck) _check(q);
            },
          )
        else ...[
          if (q.type == 'multi') Text(l10n.studyPickAll, style: text.bodyMedium),
          for (final (i, o) in q.options.indexed)
            UObjectCard(
              margin: const EdgeInsets.only(bottom: 12),
              selected: _picked.contains(o.id),
              child: UCheckRow(
                key: ValueKey('qprac-option-${o.id}'),
                title: o.mediaFileId == null
                    ? MathText(o.label)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MathText(o.label),
                          const SizedBox(height: 4),
                          MediaImage(fileId: o.mediaFileId!, height: 48, label: l10n.actOption(String.fromCharCode(65 + i))),
                        ],
                      ),
                subtitle: !_answered
                    ? null
                    : o.correct
                    ? Text(l10n.studyCorrectOption, style: text.labelLarge?.copyWith(color: context.appColors.accent))
                    : _picked.contains(o.id)
                    ? Text(l10n.qsetYourAnswer, style: text.labelLarge?.copyWith(color: context.appColors.brick))
                    : null,
                value: _picked.contains(o.id),
                onChanged: _answered
                    ? null
                    : (v) => setState(() {
                        if (q.type != 'multi') _picked.clear();
                        v ? _picked.add(o.id) : _picked.remove(o.id);
                      }),
              ),
            ),
        ],
        const SizedBox(height: 12),
        if (_answered) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              switch (right) {
                true => l10n.studyRight,
                false => l10n.studyWrong,
                null => q.isText ? l10n.qsetSelfAssess : l10n.qsetUnscored,
              },
              key: const ValueKey('qprac-feedback'),
              style: text.titleSmall,
            ),
          ),
          if (q.isText && right == false) ...[
            const SizedBox(height: 4),
            Text(l10n.qsetAccepted(q.acceptedAnswers.join(' / ')), key: const ValueKey('qprac-accepted')),
          ],
          const SizedBox(height: 12),
        ],
        UKeepClear(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!_answered) ...[
                UButton(key: const ValueKey('qprac-check'), onPressed: canCheck ? () => _check(q) : null, label: Text(l10n.studyCheck)),
                UButton.quiet(key: const ValueKey('qprac-skip'), onPressed: _next, label: Text(l10n.qsetSkip)),
              ] else if (selfAssess) ...[
                UButton.secondary(
                  key: const ValueKey('qprac-was-right'),
                  onPressed: () => _assess(q, true),
                  label: Text(l10n.qsetIWasRight),
                ),
                UButton.secondary(
                  key: const ValueKey('qprac-was-wrong'),
                  onPressed: () => _assess(q, false),
                  label: Text(l10n.qsetIWasWrong),
                ),
              ] else ...[
                UButton(
                  key: const ValueKey('qprac-next'),
                  onPressed: _next,
                  label: Text(_index + 1 >= round.length ? l10n.qsetFinish : l10n.studyNext),
                ),
                if (q.isText && right == false)
                  UButton.quiet(
                    key: const ValueKey('qprac-override'),
                    onPressed: () => setState(() => _record(q, true)),
                    label: Text(l10n.qsetIWasRight),
                  ),
              ],
              UButton.quiet(key: const ValueKey('qprac-end'), onPressed: _finish, label: Text(l10n.qsetEndPractice)),
            ],
          ),
        ),
      ],
    );
  }

  void _assess(SetItem q, bool right) {
    _record(q, right);
    _next();
  }

  Widget _result(AppLocalizations l10n) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(l10n.qsetResultTitle, style: text.titleLarge)),
        const SizedBox(height: 8),
        Text(
          _scored == 0 ? l10n.qsetResultNone : l10n.qsetResult(_right, _scored),
          key: const ValueKey('qprac-score'),
          style: text.titleMedium,
        ),
        const SizedBox(height: 8),
        if (_saving != _Saving.none)
          Semantics(
            liveRegion: true,
            child: Text(
              switch (_saving) {
                _Saving.busy => l10n.qsetSaving,
                _Saving.failed => l10n.qsetSaveFailed,
                _ => l10n.qsetSaved,
              },
              key: const ValueKey('qprac-saving'),
              style: text.bodyMedium,
            ),
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_saving == _Saving.failed)
              UButton(key: const ValueKey('qprac-retry'), onPressed: () => unawaited(_send()), label: Text(l10n.retry)),
            if (_missed.isNotEmpty)
              UButton.secondary(
                key: const ValueKey('qprac-again'),
                onPressed: _saving == _Saving.busy ? null : _again,
                label: Text(l10n.qsetPracticeWrongAgain),
              ),
            UButton.quiet(key: const ValueKey('qprac-done'), onPressed: _back, label: Text(l10n.qsetBackToSet)),
          ],
        ),
      ],
    );
  }
}
