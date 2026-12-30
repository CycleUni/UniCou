import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_labels.dart';
import '../activities/image_upload_field.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';
import 'question_sets_section.dart' show isSetConflict;

/// `/questions/{id}/edit`: one question of a set (type, prompt, options, right answers); without [itemId] a new one.
class QuestionEditorPage extends ConsumerStatefulWidget {
  const QuestionEditorPage({super.key, required this.setId, this.itemId});
  final String setId;
  final String? itemId;

  @override
  ConsumerState<QuestionEditorPage> createState() => _QuestionEditorPageState();
}

/// What the next question of a series takes from the one just saved.
typedef _Series = ({String type, int options, String chapter});

class _QuestionEditorPageState extends ConsumerState<QuestionEditorPage> {
  /// Questions added here with "save and add another"; each has an editor of its own.
  int _added = 0;
  _Series? _series;

  void _next(_Series series) {
    setState(() {
      _added++;
      _series = series;
    });
    UToaster.of(context).showSuccess(AppLocalizations.of(context).actSavedNext);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final setId = widget.setId;
    final itemId = widget.itemId;
    final loaded = ref.watch(questionSetProvider(setId));
    void back() => context.canPop() ? context.pop() : context.go(Routes.questionSet(setId));
    final s = loaded.value;
    if (s != null) {
      // Numbered as the set page does: the questions of a part together.
      final ordered = partOrder(s.items);
      final index = ordered.indexWhere((i) => i.id == itemId);
      final max = ref.watch(appConfigProvider.select((c) => c.questionSetItemsMax));
      return _Editor(
        // The form keeps what was typed when the set is read again underneath.
        key: ValueKey('$setId/$itemId/$_added'),
        setId: setId,
        initial: index < 0 ? null : ordered[index],
        chapters: [for (final p in setParts(s.items)) ?p.name],
        series: _series,
        // Not for the last question the set has room for.
        onNext: itemId == null && s.items.length + 1 < max ? _next : null,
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

  /// Keeps the picture control, and an upload running in it, when it moves below the field.
  final media = GlobalKey();
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({
    super.key,
    required this.setId,
    required this.initial,
    required this.title,
    required this.chapters,
    this.series,
    this.onNext,
  });

  /// The parts the set has, to pick from.
  final List<String> chapters;
  final String setId;
  final SetItem? initial;
  final String title;

  /// Set for the next question of a series, which starts with the focus on its text.
  final _Series? series;

  /// Saved with "save and add another"; null = there is no next one to add.
  final ValueChanged<_Series>? onNext;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final String _id = widget.initial?.id ?? const Uuid().v4();
  late String _type = widget.initial?.type ?? widget.series?.type ?? 'single';
  late final _prompt = TextEditingController(text: widget.initial?.prompt);
  late final _answers = TextEditingController(text: widget.initial?.correctText);
  late final _chapter = TextEditingController(text: widget.initial?.chapter ?? widget.series?.chapter);
  late String? _media = widget.initial?.mediaFileId;

  /// Pictures not up yet, on their way or failed: '' is the question's, otherwise the option's id.
  final _pending = <String>{};
  late final List<_OptionRow> _options = [
    for (final o in widget.initial?.options ?? [for (var i = 0; i < (widget.series?.options ?? 2); i++) SetOption.blank()]) _OptionRow(o),
  ];
  final _promptFocus = FocusNode();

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
    if (widget.series != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _promptFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _prompt.dispose();
    _promptFocus.dispose();
    _answers.dispose();
    _chapter.dispose();
    for (final o in [..._options, ..._removed]) {
      o.text.dispose();
    }
    super.dispose();
  }

  SetItem _item() {
    final text = _type == 'text';
    final answers = _answers.text.trim();
    final chapter = _chapter.text.trim();
    return SetItem(
      id: _id,
      type: _type,
      prompt: _prompt.text.trim(),
      options: text ? const [] : [for (final o in _options) o.option.copyWith(label: o.text.text.trim())],
      allowOther: !text && (widget.initial?.allowOther ?? false),
      correctText: text && answers.isNotEmpty ? answers : null,
      tags: widget.initial?.tags ?? const [],
      chapter: chapter.isEmpty ? null : chapter,
      mediaFileId: _media,
    );
  }

  bool get _dirty => !_saved && (_pending.isNotEmpty || '${_item().toJson()}' != '$_before');

  int get _answerCount => _answers.text.split('\n').where((l) => l.trim().isNotEmpty).length;

  bool get _valid =>
      _prompt.text.trim().isNotEmpty &&
      (_type == 'text' ? _answerCount <= questionTextKeyAnswersMax : _options.every((o) => o.text.text.trim().isNotEmpty));

  void _uploading(String slot, bool pending) => setState(() => pending ? _pending.add(slot) : _pending.remove(slot));

  void _setType(String type) => setState(() {
    _type = type;
    // The option rows go away with their uploads, and say nothing more.
    if (type == 'text') {
      _pending.removeWhere((slot) => slot.isNotEmpty);
      return;
    }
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

  /// [next]: an empty editor for another question follows, instead of the set.
  Future<void> _save({bool next = false}) async {
    setState(() {
      _checked = true;
      _error = null;
    });
    if (!_valid || _busy || _pending.isNotEmpty) return;
    final item = _item();
    // As it was at the press: the set may be full by the time the answer is here.
    final onNext = next ? widget.onNext : null;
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
      if (onNext != null) return onNext((type: _type, options: _options.length, chapter: item.chapter ?? ''));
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
      listenable: Listenable.merge([_prompt, _answers, _chapter, for (final o in _options) o.text]),
      child: SaveShortcut(
        onSave: _busy ? null : _save,
        child: UPage(
          // Through the navigator, so the unsaved-changes question is asked.
          leading: const UBackButton(),
          title: Text(widget.title),
          body: ListView(
            key: const ValueKey('qedit'),
            padding: const EdgeInsets.all(16).clearOfBottom(context),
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
                        focusNode: _promptFocus,
                        readOnly: _busy,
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
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ImageUploadField(
                          key: const ValueKey('qedit-media-field'),
                          purpose: UploadPurpose.setMedia,
                          fileId: _media,
                          enabled: !_busy,
                          keyPrefix: 'qedit-media',
                          label: l10n.actPromptImage,
                          onChanged: (id) => setState(() => _media = id),
                          onUploading: (v) => _uploading('', v),
                        ),
                      ),
                      const SizedBox(height: 16),
                      UTextField(
                        key: const ValueKey('qedit-chapter'),
                        controller: _chapter,
                        readOnly: _busy,
                        maxLength: questionChapterMax,
                        showCounter: false,
                        label: l10n.qsetPart,
                        onChanged: (_) => setState(() {}),
                      ),
                      if (widget.chapters.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final (i, c) in widget.chapters.indexed)
                              UChip(
                                key: ValueKey('qedit-chapter-$i'),
                                label: c,
                                selected: _chapter.text.trim() == c,
                                onSelected: _busy ? null : (v) => setState(() => _chapter.text = v ? c : ''),
                              ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      if (_type == 'text')
                        UTextField(
                          key: const ValueKey('qedit-answers'),
                          controller: _answers,
                          readOnly: _busy,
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
                        Text(_type == 'single' ? l10n.qsetOptionsSingleHint : l10n.actOptionsMultiHint, style: text.bodyMedium),
                        for (final (i, o) in _options.indexed)
                          Padding(
                            key: ValueKey(o.option.id),
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                UCheckbox(
                                  key: ValueKey('qedit-correct-$i'),
                                  semanticLabel: l10n.qsetCorrectOption(optionLetter(i)),
                                  value: o.option.correct,
                                  onChanged: _busy ? null : (v) => _mark(i, v),
                                ),
                                Expanded(child: _optionField(l10n, i, o, required)),
                                UIconButton(
                                  key: ValueKey('qedit-remove-$i'),
                                  icon: AppIcons.x,
                                  tooltip: l10n.qsetRemoveOption(optionLetter(i)),
                                  onPressed: _busy || _options.length <= 2
                                      ? null
                                      : () => setState(() {
                                          _pending.remove(o.option.id);
                                          _removed.add(_options.removeAt(i));
                                        }),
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
                      if (_pending.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(l10n.qsetPicturePending, key: const ValueKey('qedit-pending'), style: text.bodyMedium),
                          ),
                        ),
                      UKeepClear(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (widget.onNext != null)
                              UButton.secondary(
                                key: const ValueKey('qedit-save-next'),
                                onPressed: _busy || _pending.isNotEmpty ? null : () => _save(next: true),
                                label: Text(l10n.actSaveAndNew),
                              ),
                            UButton(
                              key: const ValueKey('qedit-save'),
                              busy: _busy,
                              onPressed: _pending.isNotEmpty ? null : _save,
                              label: Text(l10n.save),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// An option's text with its picture control: beside the field while there is no picture, below it otherwise, so a
  /// narrow screen keeps the field wide.
  Widget _optionField(AppLocalizations l10n, int i, _OptionRow o, String? Function(TextEditingController, String) required) {
    final slot = o.option.id;
    final field = UTextField(
      key: ValueKey('qedit-option-$i'),
      controller: o.text,
      readOnly: _busy,
      maxLines: null,
      maxLength: questionOptionMax,
      showCounter: false,
      label: l10n.actOption(optionLetter(i)),
      onChanged: _checked ? (_) => setState(() {}) : null,
      error: required(o.text, l10n.v_activities_validation_optionLabelRequired),
    );
    final picture = KeyedSubtree(
      key: o.media,
      child: ImageUploadField(
        purpose: UploadPurpose.setMedia,
        fileId: o.option.mediaFileId,
        enabled: !_busy,
        compact: true,
        keyPrefix: 'qedit-option-media-$i',
        label: l10n.actOptionImage,
        onChanged: (id) => setState(() => o.option = o.option.withMedia(id)),
        onUploading: (v) => _uploading(slot, v),
      ),
    );
    if (o.option.mediaFileId == null && !_pending.contains(slot)) {
      return Row(
        children: [
          Expanded(child: field),
          picture,
        ],
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [field, const SizedBox(height: 4), picture]);
  }
}
