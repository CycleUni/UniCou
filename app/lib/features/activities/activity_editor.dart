import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../courses/courses_repository.dart';
import 'activities_repository.dart';
import 'activity_labels.dart';
import 'activity_models.dart';

class _OptionEdit {
  _OptionEdit(String label, this.correct) : text = TextEditingController(text: label);
  final TextEditingController text;
  bool correct;
}

/// T-QST-01～06 editor for one `question`: type, prompt, options with the key, anonymity, revising,
/// time limit, title and folder. Saves as draft or ready; a stale `rev` asks whether to reload or overwrite.
/// After the first play only title and folder stay editable.
class ActivityEditor extends ConsumerStatefulWidget {
  const ActivityEditor({super.key, required this.courseId, this.activity, required this.onSaved});

  final String courseId;

  /// null = new question.
  final Activity? activity;
  final ValueChanged<Activity> onSaved;

  @override
  ConsumerState<ActivityEditor> createState() => _ActivityEditorState();
}

class _ActivityEditorState extends ConsumerState<ActivityEditor> {
  final _title = TextEditingController();
  final _prompt = TextEditingController();
  final List<_OptionEdit> _options = [];
  String _type = 'single';
  String? _folderId;
  bool _anonymous = false;
  bool _allowRevise = false;
  int? _durationSec;
  int _rev = 0;

  /// Bumped on every load so form fields that keep their own value (dropdowns) pick up the new one.
  int _formGen = 0;
  bool _busy = false;
  Object? _error;

  /// Current server copy (null until the first save of a new question).
  Activity? _saved;

  @override
  void initState() {
    super.initState();
    _load(widget.activity);
  }

  void _load(Activity? a) {
    _formGen++;
    _saved = a;
    _title.text = a?.title ?? '';
    final item = a?.item;
    _type = item?.type ?? 'single';
    _prompt.text = item?.prompt ?? '';
    for (final o in _options) {
      o.text.dispose();
    }
    _options
      ..clear()
      ..addAll(
        item == null || !item.isChoice
            ? [_OptionEdit('', false), _OptionEdit('', false)]
            : [for (final o in item.options) _OptionEdit(o.label, o.isCorrect ?? false)],
      );
    _folderId = a?.folderId;
    _anonymous = a?.anonymous ?? false;
    _allowRevise = a?.allowRevise ?? false;
    _durationSec = a?.durationSec ?? (a == null ? 60 : null);
    _rev = a?.rev ?? 0;
  }

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    for (final o in _options) {
      o.text.dispose();
    }
    super.dispose();
  }

  bool get _contentEditable => _saved?.contentEditable ?? true;

  ActivityDraft _draft(String status) => ActivityDraft(
    title: _title.text,
    folderId: _folderId,
    status: status,
    anonymous: _anonymous,
    allowRevise: _allowRevise,
    durationSec: _durationSec,
    item: ActivityItem(
      type: _type,
      prompt: _prompt.text,
      options: _type == 'text' ? const [] : [for (final o in _options) ActivityOption(label: o.text.text.trim(), isCorrect: o.correct)],
    ),
  );

  Future<void> _save(String status) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(activitiesRepositoryProvider);
    final draft = _draft(status);
    try {
      final saved = _saved;
      final result = saved == null
          ? await repo.create(widget.courseId, draft)
          : await repo.update(saved.id, rev: _rev, draft: draft, content: _contentEditable);
      if (!mounted) return;
      setState(() => _load(result));
      widget.onSaved(result);
    } on AppError catch (e) {
      if (!mounted) return;
      if (e.code == 'common.errConflict' && _saved != null) {
        setState(() => _busy = false);
        await _resolveConflict(draft);
      } else {
        setState(() => _error = e);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Someone else saved first (rev moved): reload theirs, or put mine on top of the new rev.
  Future<void> _resolveConflict(ActivityDraft draft) async {
    final l10n = AppLocalizations.of(context);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.actConflictTitle),
        content: Text(l10n.actConflictMessage),
        actions: [
          TextButton(
            key: const ValueKey('conflict-reload'),
            onPressed: () => Navigator.of(context).pop('reload'),
            child: Text(l10n.reload),
          ),
          FilledButton(
            key: const ValueKey('conflict-overwrite'),
            onPressed: () => Navigator.of(context).pop('overwrite'),
            child: Text(l10n.actConflictOverwrite),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final repo = ref.read(activitiesRepositoryProvider);
    setState(() => _busy = true);
    try {
      final current = await repo.get(_saved!.id);
      if (choice == 'reload') {
        if (mounted) setState(() => _load(current));
        widget.onSaved(current);
        return;
      }
      final result = await repo.update(current.id, rev: current.rev, draft: draft, content: current.contentEditable);
      if (!mounted) return;
      setState(() => _load(result));
      widget.onSaved(result);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setType(String t) => setState(() {
    _type = t;
    if (t == 'single') {
      var seen = false;
      for (final o in _options) {
        if (o.correct && seen) o.correct = false;
        seen = seen || o.correct;
      }
    }
  });

  void _toggleCorrect(int i) => setState(() {
    final now = !_options[i].correct;
    if (_type == 'single' && now) {
      for (final o in _options) {
        o.correct = false;
      }
    }
    _options[i].correct = now;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editable = _contentEditable && !_busy;
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const [];
    final optionsError = ErrorCodeMapper.fieldError(l10n, _error, 'items.0.options');
    final durations = {...durationPresets, _durationSec}.toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            key: ValueKey('editor-form-$_formGen'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_contentEditable)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(l10n.actLockedNotice, key: const ValueKey('act-locked'), style: theme.textTheme.bodySmall),
                ),
              SegmentedButton<String>(
                key: const ValueKey('act-type'),
                segments: [
                  for (final t in const ['single', 'multi', 'text'])
                    ButtonSegment(value: t, icon: Icon(actTypeIcon(t)), label: Text(actTypeLabel(l10n, t))),
                ],
                selected: {_type},
                onSelectionChanged: editable ? (s) => _setType(s.first) : null,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('act-prompt'),
                controller: _prompt,
                enabled: editable,
                minLines: 2,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: l10n.actPrompt,
                  border: const OutlineInputBorder(),
                  errorText: ErrorCodeMapper.fieldError(l10n, _error, 'items.0.prompt'),
                ),
              ),
              if (_type != 'text') ...[
                const SizedBox(height: 16),
                Text(_type == 'single' ? l10n.actOptionsSingleHint : l10n.actOptionsMultiHint, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                for (var i = 0; i < _options.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        IconButton(
                          key: ValueKey('opt-correct-$i'),
                          tooltip: l10n.actMarkCorrect,
                          isSelected: _options[i].correct,
                          onPressed: editable ? () => _toggleCorrect(i) : null,
                          icon: Icon(_type == 'single' ? Icons.radio_button_unchecked : Icons.check_box_outline_blank),
                          selectedIcon: Icon(
                            _type == 'single' ? Icons.radio_button_checked : Icons.check_box,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            key: ValueKey('opt-$i'),
                            controller: _options[i].text,
                            enabled: editable,
                            decoration: InputDecoration(labelText: l10n.actOption(optionLetter(i)), isDense: true),
                          ),
                        ),
                        IconButton(
                          key: ValueKey('opt-del-$i'),
                          tooltip: l10n.delete,
                          onPressed: editable && _options.length > 2 ? () => setState(() => _options.removeAt(i).text.dispose()) : null,
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                if (optionsError != null)
                  Text(
                    optionsError,
                    key: const ValueKey('options-error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('opt-add'),
                    onPressed: editable ? () => setState(() => _options.add(_OptionEdit('', false))) : null,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.actAddOption),
                  ),
                ),
              ],
              const Divider(height: 32),
              SwitchListTile(
                key: const ValueKey('act-anonymous'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.actAnonymous),
                subtitle: Text(l10n.actAnonymousHint),
                value: _anonymous,
                onChanged: editable ? (v) => setState(() => _anonymous = v) : null,
              ),
              SwitchListTile(
                key: const ValueKey('act-allow-revise'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.actAllowRevise),
                value: _allowRevise,
                onChanged: editable ? (v) => setState(() => _allowRevise = v) : null,
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int?>(
                key: const ValueKey('act-duration'),
                initialValue: _durationSec,
                decoration: InputDecoration(
                  labelText: l10n.actDuration,
                  errorText: ErrorCodeMapper.fieldError(l10n, _error, 'duration_sec'),
                ),
                items: [for (final d in durations) DropdownMenuItem(value: d, child: Text(actDurationLabel(l10n, d)))],
                onChanged: editable ? (v) => setState(() => _durationSec = v) : null,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('act-title'),
                controller: _title,
                enabled: !_busy,
                maxLength: 200,
                decoration: InputDecoration(labelText: l10n.actTitle, helperText: l10n.actTitleHint),
              ),
              DropdownButtonFormField<String?>(
                key: const ValueKey('act-folder'),
                initialValue: folders.any((f) => f.id == _folderId) ? _folderId : null,
                decoration: InputDecoration(labelText: l10n.actFolder, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'folder_id')),
                items: [
                  DropdownMenuItem(value: null, child: Text(l10n.actFolderAuto)),
                  for (final f in folders) DropdownMenuItem(value: f.id, child: Text(f.name)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _folderId = v),
              ),
              const SizedBox(height: 8),
              ErrorBanner(error: _error is AppError && (_error! as AppError).fields.isNotEmpty ? null : _error),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_contentEditable && (_saved == null || _saved!.status == 'draft'))
                    OutlinedButton(
                      key: const ValueKey('act-save-draft'),
                      onPressed: _busy ? null : () => _save('draft'),
                      child: Text(l10n.actSaveDraft),
                    ),
                  SubmitButton(key: const ValueKey('act-save'), label: l10n.save, busy: _busy, onPressed: () => _save('ready')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
