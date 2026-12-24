import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_labels.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';
import 'question_sets_section.dart' show isSetConflict;

/// `/questions/{id}/edit`: one question of a set (type, prompt, options, right answers); without [itemId] a new one.
class QuestionEditorPage extends ConsumerWidget {
  const QuestionEditorPage({super.key, required this.setId, this.itemId});
  final String setId;
  final String? itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final loaded = ref.watch(questionSetProvider(setId));
    void back() => context.canPop() ? context.pop() : context.go(Routes.questionSet(setId));
    final s = loaded.value;
    if (s != null) {
      final index = s.items.indexWhere((i) => i.id == itemId);
      return _Editor(
        // The form keeps what was typed when the set is read again underneath.
        key: ValueKey('$setId/$itemId'),
        setId: setId,
        initial: index < 0 ? null : s.items[index],
        title: index < 0 ? l10n.qsetAddQuestion : l10n.qsetEditQuestionAt(index + 1),
      );
    }
    return UPage(
      leading: UBackButton(onPressed: back),
      title: Text(l10n.qsetEditQuestion),
      body: loaded.hasError
          ? ErrorView(error: loaded.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(questionSetProvider(setId)))
          : const ULoading(),
    );
  }
}

class _OptionRow {
  _OptionRow(this.option) : text = TextEditingController(text: option.label);
  SetOption option;
  final TextEditingController text;
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({super.key, required this.setId, required this.initial, required this.title});
  final String setId;
  final SetItem? initial;
  final String title;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final String _id = widget.initial?.id ?? const Uuid().v4();
  late String _type = widget.initial?.type ?? 'single';
  late final _prompt = TextEditingController(text: widget.initial?.prompt);
  late final _answers = TextEditingController(text: widget.initial?.correctText);
  late final List<_OptionRow> _options = [
    for (final o in widget.initial?.options ?? [SetOption.blank(), SetOption.blank()]) _OptionRow(o),
  ];

  /// Rows taken out: disposed with the page, as their fields may still be on screen for a frame.
  final _removed = <_OptionRow>[];
  late final Map<String, Object?> _before = _item().toJson();
  bool _checked = false;
  bool _busy = false;
  bool _conflict = false;
  bool _saved = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _before; // what the form started with
  }

  @override
  void dispose() {
    _prompt.dispose();
    _answers.dispose();
    for (final o in [..._options, ..._removed]) {
      o.text.dispose();
    }
    super.dispose();
  }

  SetItem _item() {
    final text = _type == 'text';
    final answers = _answers.text.trim();
    return SetItem(
      id: _id,
      type: _type,
      prompt: _prompt.text.trim(),
      options: text ? const [] : [for (final o in _options) o.option.copyWith(label: o.text.text.trim())],
      allowOther: !text && (widget.initial?.allowOther ?? false),
      correctText: text && answers.isNotEmpty ? answers : null,
      tags: widget.initial?.tags ?? const [],
      chapter: widget.initial?.chapter,
    );
  }

  bool get _dirty => !_saved && '${_item().toJson()}' != '$_before';

  int get _answerCount => _answers.text.split('\n').where((l) => l.trim().isNotEmpty).length;

  bool get _valid =>
      _prompt.text.trim().isNotEmpty &&
      (_type == 'text' ? _answerCount <= questionTextKeyAnswersMax : _options.every((o) => o.text.text.trim().isNotEmpty));

  void _setType(String type) => setState(() {
    _type = type;
    if (type == 'text') return;
    while (_options.length < 2) {
      _options.add(_OptionRow(SetOption.blank()));
    }
    // One right answer at most.
    if (type == 'single') {
      final first = _options.indexWhere((o) => o.option.correct);
      for (final (i, o) in _options.indexed) {
        o.option = o.option.copyWith(correct: i == first);
      }
    }
  });

  void _mark(int index, bool correct) => setState(() {
    for (final (i, o) in _options.indexed) {
      if (i == index) {
        o.option = o.option.copyWith(correct: correct);
      } else if (_type == 'single' && correct) {
        o.option = o.option.copyWith(correct: false);
      }
    }
  });

  Future<void> _save() async {
    setState(() {
      _checked = true;
      _error = null;
    });
    if (!_valid || _busy) return;
    final item = _item();
    final set = ref.read(questionSetProvider(widget.setId).notifier);
    setState(() {
      _busy = true;
      _conflict = false;
    });
    try {
      await set.edit((items) {
        final at = items.indexWhere((i) => i.id == item.id);
        return at < 0 ? [...items, item] : ([...items]..[at] = item);
      });
      if (!mounted) return;
      setState(() => _saved = true);
      context.canPop() ? context.pop() : context.go(Routes.questionSet(widget.setId));
    } on Object catch (e) {
      Object? error = e;
      var conflict = false;
      if (isSetConflict(e)) {
        try {
          await set.reload();
          error = null;
          conflict = true;
        } on Object catch (reload) {
          error = reload;
        }
      }
      if (mounted) {
        setState(() {
          _error = error;
          _conflict = conflict;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final fieldErrors = switch (_error) {
      AppError(:final fields) => {
        for (final f in fields.entries)
          if (f.key != '_') ErrorCodeMapper.field(l10n, f.value),
      },
      _ => const <String>{},
    };
    String? required(TextEditingController c, String message) => _checked && c.text.trim().isEmpty ? message : null;
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: Listenable.merge([_prompt, _answers, for (final o in _options) o.text]),
      child: UPage(
        // Through the navigator, so the unsaved-changes question is asked.
        leading: const UBackButton(),
        title: Text(widget.title),
        body: ListView(
          key: const ValueKey('qedit'),
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    USelect<String>(
                      key: const ValueKey('qedit-type'),
                      label: l10n.qimpFieldType,
                      value: _type,
                      options: [
                        for (final t in const ['single', 'multi', 'text']) USelectOption(t, actTypeLabel(l10n, t)),
                      ],
                      onChanged: _busy ? null : _setType,
                    ),
                    const SizedBox(height: 16),
                    UTextField(
                      key: const ValueKey('qedit-prompt'),
                      controller: _prompt,
                      boxed: true,
                      minLines: 2,
                      maxLines: 8,
                      maxLength: questionPromptMax,
                      showCounter: false,
                      required: true,
                      label: l10n.actPrompt,
                      onChanged: _checked ? (_) => setState(() {}) : null,
                      error: required(_prompt, l10n.v_activities_validation_promptRequired),
                    ),
                    const SizedBox(height: 16),
                    if (_type == 'text')
                      UTextField(
                        key: const ValueKey('qedit-answers'),
                        controller: _answers,
                        boxed: true,
                        minLines: 2,
                        maxLines: 8,
                        maxLength: questionTextKeyMax,
                        showCounter: false,
                        label: l10n.qsetCorrectAnswers,
                        helper: l10n.qsetCorrectAnswersHint,
                        helperMaxLines: 4,
                        error: _checked && _answerCount > questionTextKeyAnswersMax
                            ? l10n.qsetTooManyAnswers(questionTextKeyAnswersMax)
                            : null,
                      )
                    else ...[
                      Text(_type == 'single' ? l10n.actOptionsSingleHint : l10n.actOptionsMultiHint, style: text.bodyMedium),
                      for (final (i, o) in _options.indexed)
                        Padding(
                          key: ValueKey(o.option.id),
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                label: l10n.qsetCorrectOption(optionLetter(i)),
                                child: UCheckbox(
                                  key: ValueKey('qedit-correct-$i'),
                                  value: o.option.correct,
                                  onChanged: _busy ? null : (v) => _mark(i, v),
                                ),
                              ),
                              Expanded(
                                child: UTextField(
                                  key: ValueKey('qedit-option-$i'),
                                  controller: o.text,
                                  maxLines: null,
                                  maxLength: questionOptionMax,
                                  showCounter: false,
                                  label: l10n.actOption(optionLetter(i)),
                                  onChanged: _checked ? (_) => setState(() {}) : null,
                                  error: required(o.text, l10n.v_activities_validation_optionLabelRequired),
                                ),
                              ),
                              UIconButton(
                                key: ValueKey('qedit-remove-$i'),
                                icon: AppIcons.x,
                                tooltip: l10n.qsetRemoveOption(optionLetter(i)),
                                onPressed: _busy || _options.length <= 2 ? null : () => setState(() => _removed.add(_options.removeAt(i))),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: UButton.quiet(
                          key: const ValueKey('qedit-add-option'),
                          onPressed: _busy || _options.length >= questionOptionsMax
                              ? null
                              : () => setState(() => _options.add(_OptionRow(SetOption.blank()))),
                          icon: AppIcons.plus,
                          label: Text(l10n.actAddOption),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (_conflict)
                      Semantics(
                        liveRegion: true,
                        child: Text(l10n.qsetConflict, key: const ValueKey('qedit-conflict'), style: text.bodyMedium),
                      ),
                    ErrorBanner(error: _error),
                    for (final e in fieldErrors) Text(e, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: UButton(key: const ValueKey('qedit-save'), busy: _busy, onPressed: _save, label: Text(l10n.save)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
