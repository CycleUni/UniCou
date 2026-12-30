import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/duration_field.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_preview.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_policy.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/disabled_reason.dart';
import '../courses/courses_repository.dart';
import '../exam/exam_editor_fields.dart';
import '../exam/exam_models.dart' show formatScore, parseScore;
import '../exam/question_picker.dart';
import '../peer/peer_editor.dart';
import '../question_types/hotspot.dart';
import '../question_types/hotspot_editor.dart';
import '../question_types/numeric_editor.dart';
import '../question_types/ordering.dart';
import '../question_types/ordering_editor.dart';
import '../question_types/update_needed.dart';
import '../seb/seb_settings_button.dart';
import 'activities_repository.dart';
import 'activity_defaults.dart';
import 'activity_labels.dart';
import 'activity_models.dart';
import 'image_upload_field.dart';
import 'item_sections.dart';
import 'quality_hints.dart';
import 'question_quality.dart';

class _OptionEdit {
  _OptionEdit(String label, this.correct, [this.mediaFileId, String? misconception])
    : text = TextEditingController(text: label),
      misconception = TextEditingController(text: misconception ?? '');
  final TextEditingController text;

  /// SDD §22.41.1: the misunderstanding a wrong option stands for.
  final TextEditingController misconception;
  bool correct;
  String? mediaFileId;

  void dispose() {
    text.dispose();
    misconception.dispose();
  }
}

/// Longest misconception tag (POLICY.MISCONCEPTION_MAX_CHARS).
const misconceptionMaxChars = 60;

/// A part being edited (SDD §22.96). Its items hold it, so it goes with them when others are added or removed.
class _SectionEdit {
  _SectionEdit([String title = '']) : title = TextEditingController(text: title);
  final TextEditingController title;

  String get text => title.text.trim();
}

/// One item being edited (a question has one, a set 1…100).
class _ItemEdit {
  _ItemEdit([ActivityItem? item])
    : type = item?.type ?? 'single',
      prompt = TextEditingController(text: item?.prompt ?? ''),
      requireImage = item?.requireImage ?? false,
      allowOther = item?.allowOther ?? false,
      mediaFileId = item?.mediaFileId,
      maxChars = item?.maxChars,
      points = TextEditingController(text: item?.points == null ? '' : formatScore(item!.points)),
      explanationFileId = item?.explanationFileId,
      correctText = TextEditingController(text: item?.textKeyAnswers.join('\n') ?? ''),
      drawGroup = item?.drawGroup,
      hotspot = item?.hotspot ?? const HotspotSpec(),
      numeric = NumericDraft(item?.numeric),
      ordering = OrderingDraft(item?.ordering),
      options = item == null || !item.isChoice
          ? [_OptionEdit('', false), _OptionEdit('', false)]
          : [for (final o in item.options) _OptionEdit(o.label, o.isCorrect ?? false, o.mediaFileId, o.misconception)],
      showMisconceptions = item?.options.any((o) => o.misconception != null) ?? false;

  String type;
  final TextEditingController prompt;
  final List<_OptionEdit> options;
  bool requireImage;

  /// The tag fields are folded away until asked for (open from the start when something is tagged).
  bool showMisconceptions;

  /// T-QST-13: single choice offers "Other" with a free answer.
  bool allowOther;
  String? mediaFileId;
  int? maxChars;

  /// Exam only (T-EXAM-01, S-EXAM-02).
  final TextEditingController points;
  String? explanationFileId;

  /// Exam text items (T-EXAM-07): accepted answers, one per line; blank = graded by hand.
  final TextEditingController correctText;

  /// T-EXAM-13: the draw group (a key of the exam's groups); null = every student gets it.
  String? drawGroup;

  /// The part it belongs to; consecutive items share one.
  _SectionEdit? section;

  /// P1-5: the correct regions of a hotspot item.
  HotspotSpec hotspot;

  /// P1-6: variables, formula and tolerance of a numeric item.
  final NumericDraft numeric;

  /// P1-31: the steps of an ordering item, in their correct order.
  OrderingDraft ordering;

  /// Survives reordering / removal so per-item widgets keep their state.
  final Key key = UniqueKey();

  ActivityItem toItem({bool exam = false}) => ActivityItem(
    section: (section?.text.isEmpty ?? true) ? null : section!.text,
    points: exam ? parseScore(points.text).value : null,
    explanationFileId: exam ? explanationFileId : null,
    drawGroup: exam ? drawGroup : null,
    hotspot: type == 'hotspot' ? hotspot : null,
    numeric: type == 'numeric' ? numeric.toJson() : null,
    ordering: type == 'ordering' ? ordering.toSpec() : null,
    correctText: exam && type == 'text' && !requireImage ? correctText.text : null,
    type: type,
    prompt: prompt.text,
    maxChars: type == 'text' || type == 'image' ? maxChars : null,
    requireImage: type == 'text' && requireImage,
    // SDD §22.27: exams never offer "Other" (one saved before the rule loses it on the next save).
    allowOther: !exam && type == 'single' && allowOther,
    mediaFileId: mediaFileId,
    options: type == 'single' || type == 'multi'
        ? [
            for (final o in options)
              ActivityOption(
                label: o.text.text.trim(),
                isCorrect: o.correct,
                mediaFileId: o.mediaFileId,
                misconception: o.misconception.text.trim().isEmpty ? null : o.misconception.text.trim(),
              ),
          ]
        : const [],
  );

  /// An empty item for the next question of a series: same type, number of options and settings, nothing of the question
  /// itself (its texts, pictures, answer and marked areas).
  _ItemEdit next() {
    final n = _ItemEdit();
    n.ordering.dispose();
    n
      ..type = type
      ..requireImage = requireImage
      ..allowOther = allowOther
      ..showMisconceptions = showMisconceptions
      ..maxChars = maxChars
      ..hotspot = HotspotSpec(tolerance: hotspot.tolerance)
      ..ordering = OrderingDraft(OrderingSpec(steps: [for (final _ in ordering.toSpec().steps) const OrderingStep(text: '')]));
    n.numeric
      ..relative = numeric.relative
      ..tolerance.text = numeric.tolerance.text;
    while (n.options.length < options.length) {
      n.options.add(_OptionEdit('', false));
    }
    return n;
  }

  void dispose() {
    numeric.dispose();
    ordering.dispose();
    prompt.dispose();
    points.dispose();
    correctText.dispose();
    for (final o in options) {
      o.dispose();
    }
  }
}

/// Item types the editor offers (T-QST-02–04, T-QST-08). Ordering is never scored, so not on exam papers (P1-31).
List<List<String>> _itemTypeRows({required bool ordering}) => [
  ['single', 'multi', 'text', 'image'],
  ['hotspot', 'numeric', if (ordering) 'ordering'],
];

/// Most items in a set (POLICY.ITEMS_PER_ACTIVITY_MAX).
const maxSetItems = 100;

/// Keys of the first item stay unprefixed (a plain question has only that one); later items get `item{i}-`.
String _k(int i, String name) => i == 0 ? name : 'item$i-$name';

/// T-QST-01–11 editor: a `question` (one item) or a question `set` (several items, T-QST-11); per item
/// the type (single / multi / text / image), prompt, options with the key, "require an image" (T-QST-08)
/// and pictures for the prompt and options (T-QST-10); answering alone or per group (T-QST-09),
/// anonymity, revising, time limit, title and folder. Saves as draft or ready; a stale `rev` asks whether
/// to reload or overwrite. After the first play only title and folder stay editable.
class ActivityEditor extends ConsumerStatefulWidget {
  const ActivityEditor({
    super.key,
    required this.courseId,
    this.head,
    this.activity,
    required this.onSaved,
    this.onSavedNext,
    this.initialKind = 'question',
    this.onCancel,
    this.onDirtyChanged,
  });

  final String courseId;

  /// The question's actions above the form; they scroll with it.
  final Widget? head;

  /// null = new question.
  final Activity? activity;
  final ValueChanged<Activity> onSaved;

  /// Told instead of [onSaved] by "save and add another": the editor already shows an empty question again.
  final ValueChanged<Activity>? onSavedNext;

  /// Kind of a new one (`question` / `set`).
  final String initialKind;

  /// Leaves the editor (closes the pane or the page) once edits are saved or thrown away; without it the
  /// bottom bar has no "Cancel".
  final VoidCallback? onCancel;

  /// Told whenever "has unsaved edits" flips, so a list beside the editor can ask before switching away.
  final ValueChanged<bool>? onDirtyChanged;

  @override
  ConsumerState<ActivityEditor> createState() => _ActivityEditorState();
}

class _ActivityEditorState extends ConsumerState<ActivityEditor> {
  final _title = TextEditingController();
  final List<_ItemEdit> _items = [];

  /// Every part made since the form was loaded, for their disposal: a removed one may still be on screen for a frame.
  final List<_SectionEdit> _sections = [];

  /// A save was tried with a part without a heading.
  bool _sectionMissing = false;
  String _kind = 'question';
  String _answerMode = 'individual';
  String? _folderId;
  bool _anonymous = false;
  bool _allowRevise = false;
  int? _durationSec;
  int _rev = 0;
  ExamSettings _exam = ExamSettings.forNewExam;

  /// A save was tried with a latest end that is over.
  bool _latestEndPast = false;

  /// T-EXAM-13: title fields of the draw groups, by key.
  final Map<String, TextEditingController> _groupTitles = {};

  TextEditingController _groupTitle(DrawGroup g) => _groupTitles.putIfAbsent(g.key, () => TextEditingController(text: g.title ?? ''));

  /// Bumped on every load so form fields that keep their own value (dropdowns) pick up the new one.
  int _formGen = 0;
  bool _busy = false;

  /// From the press to the answer, with the questions asked in between: a second press or Ctrl+S does nothing.
  bool _saving = false;
  Object? _error;

  /// The first prompt, where the next question of a series starts.
  final _promptFocus = FocusNode();
  final _formKey = GlobalKey();

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// A save of an exam was tried with no title.
  bool _titleMissing = false;

  /// Current server copy (null until the first save of a new question).
  Activity? _saved;

  /// The form as last loaded or saved; any difference from it is an unsaved edit.
  String _baseline = '';
  bool _reportedDirty = false;

  /// The peer form keeps its own edits; told here so switching kind can ask first (D5).
  bool _peerDirty = false;

  @override
  void initState() {
    super.initState();
    _load(widget.activity);
    // D33: a new activity starts from the teacher's last choices for its kind.
    if (widget.activity == null) _applyRemembered(_kind);
  }

  /// Applies the remembered time limit / anonymous answers / allow changing answers for [kind]. Only while the form is still
  /// untouched, and the baseline moves with it, so remembered defaults never read as unsaved edits.
  Future<void> _applyRemembered(String kind, {bool untouched = true}) async {
    final remembered = await loadActivityDefaults(ref, kind);
    if (!mounted || remembered == null || _saved != null || _kind != kind || !untouched) return;
    setState(() {
      _durationSec = remembered.durationSec;
      _anonymous = remembered.anonymous && !_isExam;
      _allowRevise = remembered.allowRevise;
      _baseline = _snapshot();
    });
  }

  void _load(Activity? a) {
    _formGen++;
    _saved = a;
    _titleMissing = false;
    _title.text = a?.title ?? '';
    _kind = a == null ? widget.initialKind : (a.isPeer ? 'peer' : (a.isExam ? 'exam' : (a.isSet ? 'set' : 'question')));
    _exam = a == null ? ExamSettings.forNewExam : (a.exam ?? const ExamSettings());
    _latestEndPast = false;
    for (final c in _groupTitles.values) {
      c.dispose();
    }
    _groupTitles.clear();
    _answerMode = a?.answerMode ?? 'individual';
    for (final i in _items) {
      i.dispose();
    }
    _items
      ..clear()
      ..addAll(a == null || a.items.isEmpty ? [_ItemEdit()] : [for (final i in a.items) _ItemEdit(i)]);
    _disposeSections();
    _sectionMissing = false;
    for (final (:title, :indexes) in sectionRuns([for (final i in a?.items ?? const <ActivityItem>[]) i.section])) {
      if (title == null) continue;
      final part = _newSection(title);
      for (final i in indexes) {
        _items[i].section = part;
      }
    }
    _folderId = a?.folderId;
    _anonymous = a?.anonymous ?? false;
    _allowRevise = a?.allowRevise ?? false;
    // A new exam starts at 30 minutes, not the single-question 60 seconds (D6).
    _durationSec = a?.durationSec ?? (a == null ? (_kind == 'exam' ? 30 * 60 : 60) : null);
    _rev = a?.rev ?? 0;
    _baseline = _snapshot();
  }

  _SectionEdit _newSection([String title = '']) {
    final part = _SectionEdit(title);
    _sections.add(part);
    return part;
  }

  void _disposeSections() {
    for (final s in _sections) {
      s.title.dispose();
    }
    _sections.clear();
  }

  /// Whether item [i] is the first of a part, so that its heading stands above it.
  bool _startsSection(int i) => _items[i].section != null && (i == 0 || _items[i - 1].section != _items[i].section);

  /// Item [i] and those after it up to the next heading go to [part].
  void _setSection(int i, _SectionEdit? part) {
    final old = _items[i].section;
    for (var k = i; k < _items.length && _items[k].section == old; k++) {
      _items[k].section = part;
    }
  }

  /// What is wrong with the heading above item [i]: two parts in a row with the same one would be read as one part.
  String? _sectionError(AppLocalizations l10n, int i) {
    final title = _items[i].section!.text;
    if (title.isEmpty) return _sectionMissing ? l10n.sectionTitleRequired : null;
    if (i > 0 && _items[i - 1].section?.text == title) return l10n.sectionTitleSame;
    return ErrorCodeMapper.fieldError(l10n, _error, 'items.$i.section');
  }

  /// A part without a heading, or with the one of the part before.
  bool get _sectionsWrong => [
    for (var i = 0; i < _items.length; i++)
      if (_startsSection(i)) i,
  ].any((i) => _items[i].section!.text.isEmpty || (i > 0 && _items[i - 1].section?.text == _items[i].section!.text));

  /// An empty editor for the next question, with what a series shares. Only a single question has one: a set or an exam holds
  /// its questions together and has "add a question" for them, and a peer review is one piece of work.
  void _loadNext() {
    final item = _items.first.next();
    final (folderId, answerMode, anonymous, allowRevise, durationSec) = (_folderId, _answerMode, _anonymous, _allowRevise, _durationSec);
    _load(null);
    _items.removeAt(0).dispose();
    _items.add(item);
    _kind = 'question';
    _folderId = folderId;
    _answerMode = answerMode;
    _anonymous = anonymous;
    _allowRevise = allowRevise;
    _durationSec = durationSec;
    _baseline = _snapshot();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final form = _formKey.currentContext;
      if (!mounted || form == null) return;
      Scrollable.of(form).position.jumpTo(0);
      _promptFocus.requestFocus();
    });
  }

  String _snapshot() => jsonEncode(_draft('draft').toJson());

  /// A peer review keeps its own form (PeerEditor): not tracked here.
  bool get _dirty => _kind != 'peer' && _snapshot() != _baseline;

  /// Every text the form edits; the guard below rebuilds on any of them.
  Listenable get _edits => Listenable.merge([
    _title,
    for (final i in _items) ...[
      i.prompt,
      i.points,
      i.correctText,
      for (final o in i.options) ...[o.text, o.misconception],
    ],
    for (final s in _sections) s.title,
    ..._groupTitles.values,
  ]);

  /// Leaving with edits asks first (same wording as the grading page).
  Future<bool> _confirmDiscard() {
    final l10n = AppLocalizations.of(context);
    return confirm(context, title: l10n.actUnsavedTitle, message: l10n.actUnsavedMessage, confirmLabel: l10n.actDiscard, destructive: true);
  }

  Future<void> _cancel() async {
    if (_dirty && !await _confirmDiscard()) return;
    if (!mounted) return;
    // Back to the saved copy first, so the route guard no longer sees edits.
    setState(() => _load(_saved));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onCancel?.call();
    });
  }

  @override
  void dispose() {
    for (final c in _groupTitles.values) {
      c.dispose();
    }
    _title.dispose();
    _promptFocus.dispose();
    for (final i in _items) {
      i.dispose();
    }
    _disposeSections();
    super.dispose();
  }

  bool get _contentEditable => _saved?.contentEditable ?? true;

  bool get _itemsFrozen => _saved?.itemsFrozen ?? false;

  /// Tags typed on a frozen question: those that differ from the saved copy, by option id.
  Map<String, String?> get _changedTags {
    final saved = _saved?.items ?? const <ActivityItem>[];
    final tags = <String, String?>{};
    for (var i = 0; i < saved.length && i < _items.length; i++) {
      for (var j = 0; j < saved[i].options.length && j < _items[i].options.length; j++) {
        final option = saved[i].options[j];
        final typed = _items[i].options[j].misconception.text.trim();
        if (option.id != null && typed != (option.misconception ?? '')) tags[option.id!] = typed.isEmpty ? null : typed;
      }
    }
    return tags;
  }

  /// The server names a refused tag by its place in that request ([ids]); the form knows it by item and option.
  AppError _onTagFields(AppError e, List<String> ids) {
    final paths = <String, String>{
      for (final (i, item) in (_saved?.items ?? const <ActivityItem>[]).indexed)
        for (final (j, option) in item.options.indexed)
          if (option.id != null) option.id!: 'items.$i.options.$j.misconception',
    };
    String path(String field) {
      final n = int.tryParse(RegExp(r'^options\.(\d+)\.misconception$').firstMatch(field)?.group(1) ?? '');
      return n == null || n >= ids.length ? field : paths[ids[n]] ?? field;
    }

    return AppError(code: e.code, status: e.status, fields: {for (final f in e.fields.entries) path(f.key): f.value}, extra: e.extra);
  }

  /// Saves over [current]. Once the questions are frozen only their misconception tags can change, by their own call.
  Future<Activity> _update(ActivitiesRepository repo, Activity current, int rev, ActivityDraft draft) async {
    var at = rev;
    if (current.itemsFrozen) {
      final tags = _changedTags;
      if (tags.isNotEmpty) {
        try {
          final tagged = await repo.setMisconceptions(current.id, rev: at, tags: tags);
          // Kept if the rest fails: trying again starts from this rev.
          at = _rev = tagged.rev;
        } on AppError catch (e) {
          throw _onTagFields(e, tags.keys.toList());
        }
      }
    }
    return repo.update(current.id, rev: at, draft: draft, content: current.contentEditable, items: !current.itemsFrozen);
  }

  bool get _isExam => _kind == 'exam';

  /// Items edited together: a set or an exam.
  bool get _multiItem => _kind == 'set' || _isExam;

  ActivityDraft _draft(String status) => ActivityDraft(
    kind: _kind,
    title: _title.text,
    folderId: _folderId,
    status: status,
    // Sent when it matters: group, or switching an existing group activity back.
    answerMode: _answerMode == 'group' || (_saved?.isGroup ?? false) ? _answerMode : null,
    anonymous: _anonymous && !_isExam,
    // An exam's hand-in is final.
    allowRevise: _allowRevise && !_isExam,
    durationSec: _durationSec,
    items: [for (final i in _multiItem ? _items : _items.take(1)) i.toItem(exam: _isExam)],
    exam: _isExam ? _exam : null,
  );

  /// T-EXAM-13: what the draw-group checks need of each item.
  List<DrawItemInfo> get _drawInfo => [
    for (final i in _items) (drawGroup: i.drawGroup, points: parseScore(i.points.text).value, type: i.type),
  ];

  /// Groups that would be refused (no items, pick out of range, points that differ) block saving.
  bool get _drawGroupsOk => !_isExam || drawGroupsValid(_exam.drawGroups, _drawInfo);

  /// Groups changed: items of a removed group become fixed again; titles of removed groups go.
  void _setDrawGroups(List<DrawGroup> groups) => setState(() {
    final keys = {for (final g in groups) g.key};
    for (final i in _items) {
      if (i.drawGroup != null && !keys.contains(i.drawGroup)) i.drawGroup = null;
    }
    for (final k in [..._groupTitles.keys]) {
      if (!keys.contains(k)) _groupTitles.remove(k)?.dispose();
    }
    _exam = _exam.copyWith(drawGroups: groups);
  });

  /// The field at fault can be far from the save button: say so here and bring it into view.
  void _pointToError() {
    UToaster.of(context).show(AppLocalizations.of(context).formCheckFields);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showFirstFieldError(context);
    });
  }

  /// [next]: an empty editor for another question follows, instead of the saved one.
  Future<void> _save(String status, {bool next = false}) async {
    if (_saving) return;
    _saving = true;
    try {
      await _checkAndSave(status, next: next);
    } finally {
      _saving = false;
    }
  }

  Future<void> _checkAndSave(String status, {required bool next}) async {
    // Points the backend would refuse anyway are shown under their fields (T-EXAM-01).
    if (_isExam && _items.any((i) => parseScore(i.points.text).error != null)) return _pointToError();
    if (_contentEditable && !_drawGroupsOk) return _pointToError();
    if (_multiItem && _contentEditable && !_itemsFrozen && _sectionsWrong) {
      setState(() => _sectionMissing = true);
      return _pointToError();
    }
    if (_isExam && !ExamSettings.validPageSize(_exam.pageSize)) return _pointToError();
    if (_isExam && _contentEditable && _exam.isPersonal) {
      final end = _exam.latestEndAt;
      if (end != null && end <= DateTime.now().millisecondsSinceEpoch) {
        setState(() => _latestEndPast = true);
        return _pointToError();
      }
    }
    // An exam is not named after its first question: students would read it in lists.
    if (_isExam && _title.text.trim().isEmpty) {
      setState(() => _titleMissing = true);
      return _pointToError();
    }
    // Five minutes or less collects the whole class almost at once: confirm it is meant (D6).
    if (_isExam && _durationSec != null && _durationSec! <= 5 * 60) {
      final l10n = AppLocalizations.of(context);
      final ok = await confirm(
        context,
        title: l10n.examShortDurationTitle,
        message: l10n.examShortDurationMessage,
        confirmLabel: l10n.save,
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _titleMissing = false;
      _busy = true;
      _error = null;
    });
    final repo = ref.read(activitiesRepositoryProvider);
    final draft = _draft(status);
    try {
      final saved = _saved;
      final result = saved == null
          ? await repo.create(widget.courseId, draft, idempotencyKey: _createKey.value)
          : await _update(repo, saved, _rev, draft);
      _createKey.rotate();
      if (!mounted) return;
      // D33: the choices just saved start the next new activity of this kind.
      unawaited(
        rememberActivityDefaults(
          ref,
          _kind,
          ActivityDefaults(durationSec: _durationSec, anonymous: _anonymous && !_isExam, allowRevise: _allowRevise && !_isExam),
        ),
      );
      if (next) {
        setState(_loadNext);
        UToaster.of(context).showSuccess(AppLocalizations.of(context).actSavedNext);
        widget.onSavedNext?.call(result);
      } else {
        setState(() => _load(result));
        widget.onSaved(result);
      }
    } on AppError catch (e) {
      if (!mounted) return;
      if (e.code == 'common.errConflict' && _saved != null) {
        setState(() => _busy = false);
        await _resolveConflict(draft);
      } else {
        setState(() => _error = e);
        if (e.fields.isNotEmpty) _pointToError();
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
    final choice = await showUDialog<String>(
      context: context,
      builder: (context) => UDialog(
        title: Text(l10n.actConflictTitle),
        content: Text(l10n.actConflictMessage),
        actions: [
          UButton.quiet(
            key: const ValueKey('conflict-reload'),
            onPressed: () => Navigator.of(context).pop('reload'),
            label: Text(l10n.reload),
          ),
          UButton(
            key: const ValueKey('conflict-overwrite'),
            onPressed: () => Navigator.of(context).pop('overwrite'),
            label: Text(l10n.actConflictOverwrite),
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
      final result = await _update(repo, current, current.rev, draft);
      if (!mounted) return;
      setState(() => _load(result));
      widget.onSaved(result);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// T-EXAM-08: add questions of another course (a snapshot; pictures copied into this course). An untouched
  /// blank first item is replaced.
  Future<void> _pickFromOtherCourse() async {
    final blank = _items.length == 1 && _items.first.prompt.text.trim().isEmpty && _items.first.options.every((o) => o.text.text.isEmpty);
    final room = maxSetItems - (blank ? 0 : _items.length);
    final picked = await showUDialog<List<ActivityItem>>(
      context: context,
      builder: (_) => QuestionPickerDialog(courseId: widget.courseId, room: room),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      // They come without a part of their own and go on with the last one here.
      final part = _items.last.section;
      if (blank) _items.removeAt(0).dispose();
      // SDD §22.32.8: questions brought in from elsewhere are fixed items.
      _items.addAll([
        for (final i in picked)
          _ItemEdit(i)
            ..drawGroup = null
            ..section = part,
      ]);
    });
  }

  void _setType(_ItemEdit item, String t) => setState(() {
    item.type = t;
    if (t == 'single') {
      var seen = false;
      for (final o in item.options) {
        if (o.correct && seen) o.correct = false;
        seen = seen || o.correct;
      }
    }
  });

  void _toggleCorrect(_ItemEdit item, int i) => setState(() {
    final now = !item.options[i].correct;
    if (item.type == 'single' && now) {
      for (final o in item.options) {
        o.correct = false;
      }
    }
    item.options[i].correct = now;
  });

  Widget _itemEditor(BuildContext context, int index, bool enabled) {
    final editable = enabled && !_itemsFrozen;
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final item = _items[index];
    final optionsError = ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.options');
    final isChoice = item.type == 'single' || item.type == 'multi';
    return Column(
      key: item.key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Two rows: five or more types do not fit one on a phone.
        Column(
          key: ValueKey(_k(index, 'act-type')),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (row, types) in _itemTypeRows(
              ordering: item.type == 'ordering' || (!_isExam && ref.watch(appConfigProvider).orderingEnabled),
            ).indexed) ...[
              if (row > 0) const SizedBox(height: 8),
              USegmented<String>(
                expand: true,
                segments: [for (final t in types) USegment(value: t, icon: actTypeIcon(t), label: actTypeLabel(l10n, t))],
                selected: item.type,
                onChanged: editable ? (t) => _setType(item, t) : null,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        UTextField(
          key: ValueKey(_k(index, 'act-prompt')),
          controller: item.prompt,
          focusNode: index == 0 ? _promptFocus : null,
          enabled: editable,
          minLines: 2,
          maxLines: 8,
          boxed: true,
          label: l10n.actPrompt,
          helper: l10n.mathSyntaxHint(mathSyntaxExamples),
          error: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.prompt'),
        ),
        MathPreview(
          key: ValueKey(_k(index, 'math-preview')),
          texts: [
            (controller: item.prompt, caption: null),
            if (isChoice)
              for (var i = 0; i < item.options.length; i++) (controller: item.options[i].text, caption: optionLetter(i)),
          ],
        ),
        const SizedBox(height: 16),
        ImageUploadField(
          key: ValueKey('${item.key}-media'),
          courseId: widget.courseId,
          purpose: UploadPurpose.itemMedia,
          fileId: item.mediaFileId,
          enabled: editable,
          keyPrefix: _k(index, 'item-media'),
          label: l10n.actPromptImage,
          onChanged: (id) => setState(() => item.mediaFileId = id),
        ),
        if (ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.media_file_id') case final e?)
          Text(e, style: TextStyle(color: theme.colorScheme.error)),
        if (item.type == 'text')
          USwitchRow(
            key: ValueKey(_k(index, 'act-require-image')),
            padding: EdgeInsets.zero,
            title: Text(l10n.actRequireImage),
            subtitle: Text(l10n.actRequireImageHint),
            value: item.requireImage,
            onChanged: editable ? (v) => setState(() => item.requireImage = v) : null,
          ),
        // T-EXAM-07: an exam text item may carry a key and is then scored automatically.
        if (_isExam && item.type == 'text' && !item.requireImage)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: UTextField(
              key: ValueKey(_k(index, 'exam-key')),
              controller: item.correctText,
              enabled: editable,
              minLines: 1,
              maxLines: 5,
              boxed: true,
              label: l10n.examKeyLabel,
              helper: l10n.examKeyHint,
              error: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.correct_text'),
            ),
          ),
        if (item.type == 'hotspot')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: HotspotEditor(
              key: ValueKey(_k(index, 'hotspot-editor')),
              fileId: item.mediaFileId,
              spec: item.hotspot,
              enabled: editable,
              error: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.hotspot'),
              onChanged: (s) => setState(() => item.hotspot = s),
            ),
          ),
        if (item.type == 'numeric')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: NumericEditor(
              key: ValueKey(_k(index, 'numeric-editor')),
              courseId: widget.courseId,
              draft: item.numeric,
              prompt: item.prompt,
              enabled: editable,
              error: numericError(l10n, _error, 'items.$index.numeric') ?? ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.type'),
              onChanged: () => setState(() {}),
            ),
          ),
        if (item.type == 'ordering')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OrderingEditor(
              key: ValueKey(_k(index, 'ordering-editor')),
              draft: item.ordering,
              enabled: editable,
              error: orderingError(l10n, _error, index),
              onChanged: () => setState(() {}),
            ),
          ),
        if (item.type == 'image')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(l10n.actImageAnswerHint, style: theme.textTheme.bodyMedium),
          ),
        if (isChoice) ...[
          const SizedBox(height: 16),
          Text(item.type == 'single' ? l10n.actOptionsSingleHint : l10n.actOptionsMultiHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          for (var i = 0; i < item.options.length; i++) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  UIconButton(
                    key: ValueKey(_k(index, 'opt-correct-$i')),
                    tooltip: l10n.actMarkCorrect,
                    selected: item.options[i].correct,
                    onPressed: editable ? () => _toggleCorrect(item, i) : null,
                    icon: item.options[i].correct
                        ? (item.type == 'single' ? AppIcons.circleDot : AppIcons.squareCheck)
                        : (item.type == 'single' ? AppIcons.circle : AppIcons.square),
                  ),
                  Expanded(
                    child: UTextField(
                      key: ValueKey(_k(index, 'opt-$i')),
                      controller: item.options[i].text,
                      enabled: editable,
                      label: l10n.actOption(optionLetter(i)),
                      dense: true,
                    ),
                  ),
                  ImageUploadField(
                    key: ValueKey('${item.key}-opt-media-${identityHashCode(item.options[i])}'),
                    courseId: widget.courseId,
                    purpose: UploadPurpose.optionMedia,
                    fileId: item.options[i].mediaFileId,
                    enabled: editable,
                    compact: true,
                    keyPrefix: _k(index, 'opt-media-$i'),
                    label: l10n.actOptionImage,
                    onChanged: (id) => setState(() => item.options[i].mediaFileId = id),
                  ),
                  UIconButton(
                    key: ValueKey(_k(index, 'opt-del-$i')),
                    tooltip: l10n.delete,
                    onPressed: editable && item.options.length > 2 ? () => setState(() => item.options.removeAt(i).dispose()) : null,
                    icon: AppIcons.x,
                  ),
                ],
              ),
            ),
            if (item.showMisconceptions && !item.options[i].correct)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 48, bottom: 8),
                child: UTextField(
                  key: ValueKey(_k(index, 'opt-misconception-$i')),
                  controller: item.options[i].misconception,
                  enabled: !_busy,
                  maxLength: misconceptionMaxChars,
                  label: l10n.actMisconceptionLabel(optionLetter(i)),
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.options.$i.misconception'),
                  dense: true,
                ),
              ),
          ],
          if (optionsError != null)
            Text(
              optionsError,
              key: ValueKey(_k(index, 'options-error')),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          // SDD §22.41.2: follows the typing; never blocks saving.
          if (editable)
            ListenableBuilder(
              listenable: Listenable.merge([for (final o in item.options) o.text]),
              builder: (context, _) => QualityHints(
                key: ValueKey(_k(index, 'quality-hints')),
                warnings: checkOptions([
                  for (final o in item.options) (label: o.text.text, correct: o.correct, hasImage: o.mediaFileId != null),
                ]),
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: UButton.quiet(
              key: ValueKey(_k(index, 'opt-add')),
              onPressed: editable ? () => setState(() => item.options.add(_OptionEdit('', false))) : null,
              icon: AppIcons.plus,
              label: Text(l10n.actAddOption),
            ),
          ),
          USwitchRow(
            key: ValueKey(_k(index, 'act-misconceptions')),
            padding: EdgeInsets.zero,
            title: Text(l10n.actMisconceptionToggle),
            subtitle: Text(l10n.actMisconceptionHint),
            value: item.showMisconceptions,
            // Folding them away keeps what was typed.
            onChanged: (v) => setState(() => item.showMisconceptions = v),
          ),
          if (item.type == 'single' && !_isExam)
            USwitchRow(
              key: ValueKey(_k(index, 'act-allow-other')),
              padding: EdgeInsets.zero,
              title: Text(l10n.actAllowOther),
              subtitle: Text(l10n.actAllowOtherHint),
              value: item.allowOther,
              onChanged: editable ? (v) => setState(() => item.allowOther = v) : null,
            )
          // An exam item saved with "Other" before exams refused it: say why it goes off on saving.
          else if (item.type == 'single' && item.allowOther)
            USwitchRow(
              key: ValueKey(_k(index, 'act-allow-other')),
              padding: EdgeInsets.zero,
              title: Text(l10n.actAllowOther),
              subtitle: Text(l10n.actAllowOtherExam),
              value: false,
              onChanged: null,
            ),
        ],
        // T-EXAM-13: which draw group the item is in (only once the exam has groups).
        if (_isExam && _exam.drawGroups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SizedBox(
                width: 280,
                child: ExamItemDrawGroupField(
                  key: ValueKey(_k(index, 'item-draw-group')),
                  groups: _exam.drawGroups,
                  value: item.drawGroup,
                  enabled: editable,
                  error: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.draw_group'),
                  onChanged: (g) => setState(() => item.drawGroup = g),
                ),
              ),
            ),
          ),
        if (_isExam)
          ExamItemFields(
            courseId: widget.courseId,
            keyPrefix: index == 0 ? '' : 'item$index-',
            points: item.points,
            explanationFileId: item.explanationFileId,
            enabled: editable,
            pointsError: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.points'),
            explanationError: ErrorCodeMapper.fieldError(l10n, _error, 'items.$index.explanation_file_id'),
            onPointsChanged: () => setState(() {}),
            onExplanationChanged: (id) => setState(() => item.explanationFileId = id),
          ),
      ],
    );
  }

  /// Switching the kind of a new activity. Leaving the peer form unmounts it, so its unsaved
  /// edits ask first (D5). An exam inherits 30 minutes instead of the single-question 60
  /// seconds, unless the teacher already set a time of their own (D6).
  Future<void> _setKind(String kind) async {
    if (kind == _kind) return;
    if (_kind == 'peer' && _peerDirty && !await UnsavedGuard.confirmDiscard(context)) return;
    if (!mounted) return;
    final untouched = !_dirty;
    setState(() {
      _kind = kind;
      if (kind == 'exam' && (_durationSec == null || _durationSec == 60)) _durationSec = 30 * 60;
      // Switching kind alone is not an edit: the new kind's baseline is its remembered defaults.
      if (untouched) _baseline = _snapshot();
    });
    // Remembered defaults land in the background: nothing after this depends on them, and
    // _applyRemembered itself checks the form is still untouched and on this kind before applying.
    if (kind != 'peer') unawaited(_applyRemembered(kind, untouched: untouched));
  }

  /// Kind of a new activity: question / set / exam / peer review (M5-F05). D32: the selected kind carries
  /// one line on how it differs, and the form states that the kind cannot change after creation (the picker
  /// is only shown for a new activity, so saving is the point of no return).
  Widget _kindPicker(BuildContext context, AppLocalizations l10n, bool editable) {
    final theme = Theme.of(context);
    final hint = switch (_kind) {
      'set' => l10n.actKindSetHint,
      'exam' => l10n.actKindExamHint,
      'peer' => l10n.actKindPeerHint,
      _ => l10n.actKindQuestionHint,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        USegmented<String>(
          key: const ValueKey('act-kind'),
          expand: true,
          segments: [
            USegment(value: 'question', icon: AppIcons.fileQuestionMark, label: l10n.actKindQuestion),
            USegment(value: 'set', icon: AppIcons.library, label: l10n.actKindSet),
            USegment(value: 'exam', icon: AppIcons.clipboardList, label: l10n.examKind),
            USegment(value: 'peer', icon: actTypeIcon('peer'), label: l10n.actKindPeer),
          ],
          selected: _kind,
          onChanged: editable ? _setKind : null,
        ),
        const SizedBox(height: 8),
        Text(hint, key: const ValueKey('act-kind-hint'), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text(
          l10n.actKindLockedHint,
          key: const ValueKey('act-kind-locked'),
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editable = _contentEditable && !_busy;
    // Saving a kind this App does not know as a question would change it.
    if (_saved?.isUnsupported ?? false) {
      return UHeadBody(
        head: widget.head,
        slivers: const [
          SliverPadding(
            padding: EdgeInsets.all(16),
            sliver: SliverToBoxAdapter(child: UpdateNeeded.activity()),
          ),
        ],
      );
    }
    // M5-F05: a peer review has criteria instead of items.
    if (_kind == 'peer') {
      return PeerEditor(
        key: ValueKey('peer-editor-${_saved?.id}'),
        courseId: widget.courseId,
        activity: _saved,
        onSaved: widget.onSaved,
        head: widget.head,
        header: _saved == null ? _kindPicker(context, l10n, editable) : null,
        onDirtyChanged: (dirty) {
          if (dirty == _peerDirty) return;
          setState(() => _peerDirty = dirty);
          widget.onDirtyChanged?.call(dirty);
        },
      );
    }
    final folders = ref.watch(foldersProvider(widget.courseId)).value ?? const [];
    final isSet = _multiItem;
    // T-EXAM-13: a draw group the server would refuse keeps it from saving (the reason is under the group).
    final save = _drawGroupsOk || !_contentEditable ? () => _save('ready') : null;
    final cancel = widget.onCancel == null
        ? null
        : UButton.quiet(key: const ValueKey('act-cancel'), onPressed: _busy ? null : _cancel, label: Text(l10n.cancel));
    final saves = UKeepClear(
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (_contentEditable && (_saved == null || _saved!.status == 'draft'))
            UButton.secondary(
              key: const ValueKey('act-save-draft'),
              onPressed: _busy || !_drawGroupsOk ? null : () => _save('draft'),
              label: Text(l10n.actSaveDraft),
            ),
          if (_saved == null && _kind == 'question')
            UButton.secondary(
              key: const ValueKey('act-save-next'),
              onPressed: _busy ? null : () => _save('ready', next: true),
              label: Text(l10n.actSaveAndNew),
            ),
          SubmitButton(key: const ValueKey('act-save'), label: l10n.save, busy: _busy, onPressed: save),
        ],
      ),
    );
    final form = SingleChildScrollView(
      padding: EdgeInsets.zero.clearOfBottom(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?widget.head,
          Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              key: _formKey,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  key: ValueKey('editor-form-$_formGen'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_itemsFrozen)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(l10n.actLockedNoticeTags, key: const ValueKey('act-locked'), style: theme.textTheme.bodyMedium),
                      ),
                    if (_saved == null) ...[_kindPicker(context, l10n, editable), const SizedBox(height: 24)],
                    // The title first, where a required exam title is seen before the items (D6).
                    UTextField(
                      key: const ValueKey('act-title'),
                      controller: _title,
                      enabled: !_busy,
                      maxLength: 200,
                      label: l10n.actTitle,
                      helper: _isExam ? l10n.actTitleHintExam : l10n.actTitleHint,
                      error: _titleMissing
                          ? ErrorCodeMapper.field(l10n, 'exam.validation.titleRequired')
                          : ErrorCodeMapper.fieldError(l10n, _error, 'title'),
                      onChanged: (_) {
                        if (_titleMissing) setState(() => _titleMissing = false);
                      },
                    ),
                    const SizedBox(height: 24),
                    if (!isSet)
                      _itemEditor(context, 0, editable)
                    else ...[
                      if (ErrorCodeMapper.fieldError(l10n, _error, 'items') case final e?)
                        Text(
                          e,
                          key: const ValueKey('items-error'),
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      for (var i = 0; i < _items.length; i++) ...[
                        if (_startsSection(i))
                          SectionTitleField(
                            key: ObjectKey(_items[i].section),
                            index: i,
                            controller: _items[i].section!.title,
                            enabled: editable && !_itemsFrozen,
                            error: _sectionError(l10n, i),
                            onChanged: () => setState(() {}),
                            // Its questions go on with the part before, if there is one.
                            onRemove: () => setState(() => _setSection(i, i == 0 ? null : _items[i - 1].section)),
                          ),
                        UObjectCard(
                          key: ValueKey('set-item-$i'),
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text(l10n.actItemNo(i + 1), style: theme.textTheme.titleSmall)),
                                  if (!_startsSection(i))
                                    UIconButton(
                                      key: ValueKey('section-start-$i'),
                                      tooltip: l10n.sectionStart,
                                      onPressed: editable && !_itemsFrozen ? () => setState(() => _setSection(i, _newSection())) : null,
                                      icon: AppIcons.rows2,
                                    ),
                                  UIconButton(
                                    key: ValueKey('item-del-$i'),
                                    tooltip: l10n.actRemoveItem,
                                    onPressed: editable && !_itemsFrozen && _items.length > 1
                                        ? () => setState(() => _items.removeAt(i).dispose())
                                        : null,
                                    icon: AppIcons.trash2,
                                  ),
                                ],
                              ),
                              _itemEditor(context, i, editable),
                            ],
                          ),
                        ),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          UButton.secondary(
                            key: const ValueKey('item-add'),
                            onPressed: editable && !_itemsFrozen && _items.length < maxSetItems
                                ? () => setState(() => _items.add(_ItemEdit()..section = _items.last.section))
                                : null,
                            icon: AppIcons.plus,
                            label: Text(l10n.actAddItem),
                          ),
                          if (_isExam)
                            UButton.secondary(
                              key: const ValueKey('exam-pick-other'),
                              onPressed: editable && !_itemsFrozen && _items.length < maxSetItems ? _pickFromOtherCourse : null,
                              icon: pickFromOtherCourseIcon,
                              label: Text(l10n.pickTitle),
                            ),
                        ],
                      ),
                    ],
                    const RuleDivider(height: 32),
                    if (_isExam) ...[
                      Builder(
                        builder: (context) {
                          // T-EXAM-13: each student's items and full marks (fixed items + pick of every group).
                          final shape = examPaperShape([for (final i in _items) i.toItem(exam: true)], _exam.drawGroups);
                          return ExamSettingsFields(
                            settings: _exam,
                            enabled: editable,
                            locked: !_contentEditable,
                            total: shape.totalPoints,
                            itemsPerStudent: _exam.drawGroups.isEmpty ? null : shape.itemsPerStudent,
                            pageSizeError: ErrorCodeMapper.fieldError(l10n, _error, 'exam.page_size'),
                            onChanged: (v) => setState(() => _exam = v),
                          );
                        },
                      ),
                      const RuleDivider(height: 32),
                      ExamDrawGroupsFields(
                        groups: _exam.drawGroups,
                        items: _drawInfo,
                        titles: _groupTitle,
                        enabled: editable && !_itemsFrozen,
                        onChanged: _setDrawGroups,
                        serverError: (gi) =>
                            ErrorCodeMapper.fieldError(l10n, _error, 'exam.draw_groups.$gi.pick') ??
                            ErrorCodeMapper.fieldError(l10n, _error, 'exam.draw_groups.$gi'),
                      ),
                      // Safe Exam Browser: an exam that exists can ask students to use it.
                      if (_saved case final saved?) ...[
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SebSettingsButton(courseId: widget.courseId, activityId: saved.id),
                        ),
                      ],
                      const RuleDivider(height: 32),
                    ],
                    if (!_isExam) ...[
                      USwitchRow(
                        key: const ValueKey('act-group'),
                        padding: EdgeInsets.zero,
                        title: Text(l10n.actGroupMode),
                        subtitle: Text(ErrorCodeMapper.fieldError(l10n, _error, 'answer_mode') ?? l10n.actGroupModeHint),
                        value: _answerMode == 'group',
                        onChanged: editable ? (v) => setState(() => _answerMode = v ? 'group' : 'individual') : null,
                      ),
                      USwitchRow(
                        key: const ValueKey('act-anonymous'),
                        padding: EdgeInsets.zero,
                        title: Text(l10n.actAnonymous),
                        subtitle: Text(l10n.actAnonymousHint),
                        value: _anonymous,
                        onChanged: editable ? (v) => setState(() => _anonymous = v) : null,
                      ),
                    ],
                    if (!_isExam) ...[
                      USwitchRow(
                        key: const ValueKey('act-allow-revise'),
                        padding: EdgeInsets.zero,
                        title: Text(l10n.actAllowRevise),
                        value: _allowRevise,
                        onChanged: editable ? (v) => setState(() => _allowRevise = v) : null,
                      ),
                      const SizedBox(height: 8),
                    ],
                    DurationField(
                      id: 'act-duration',
                      label: l10n.actDuration,
                      valueSec: _durationSec,
                      errorText: ErrorCodeMapper.fieldError(l10n, _error, 'duration_sec'),
                      onChanged: editable ? (v) => setState(() => _durationSec = v) : null,
                    ),
                    if (_isExam) ...[
                      const SizedBox(height: 16),
                      ExamTimingFields(
                        settings: _exam,
                        durationSec: _durationSec,
                        zone: ref.watch(courseZoneProvider(widget.courseId)),
                        enabled: editable,
                        latestEndError: _latestEndPast || ErrorCodeMapper.fieldError(l10n, _error, 'exam.latest_end_at') != null
                            ? l10n.examSetLatestEndPast
                            : null,
                        onChanged: (v) => setState(() {
                          _exam = v;
                          _latestEndPast = false;
                        }),
                      ),
                    ],
                    const SizedBox(height: 16),
                    USelect<String?>(
                      key: const ValueKey('act-folder'),
                      value: folders.any((f) => f.id == _folderId) ? _folderId : null,
                      label: l10n.actFolder,
                      error: ErrorCodeMapper.fieldError(l10n, _error, 'folder_id'),
                      options: [USelectOption(null, l10n.actFolderAuto), for (final f in folders) USelectOption(f.id, f.name)],
                      onChanged: _busy ? null : (v) => setState(() => _folderId = v),
                    ),
                    const SizedBox(height: 8),
                    ErrorBanner(error: _error is AppError && (_error! as AppError).fields.isNotEmpty ? null : _error),
                    const SizedBox(height: 16),
                    // Cancel sits on the left of the bar, save on the right; with large text each has the whole width.
                    if (cancel == null)
                      saves
                    else if (uStacksActions(context)) ...[
                      Align(alignment: AlignmentDirectional.centerStart, child: cancel),
                      const SizedBox(height: 8),
                      saves,
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          cancel,
                          Expanded(child: saves),
                        ],
                      ),
                    // D36: a disabled save says why, next to the button.
                    if (_busy)
                      DisabledReason(key: const ValueKey('act-save-disabled-reason'), reason: l10n.disabledReasonBusy)
                    else if (_contentEditable && !_drawGroupsOk)
                      DisabledReason(key: const ValueKey('act-save-disabled-reason'), reason: l10n.actSaveDisabledDrawGroups),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    // Edits not saved yet: leaving by back or by picking another question asks first.
    return ListenableBuilder(
      listenable: _edits,
      child: form,
      builder: (context, child) {
        final dirty = _dirty;
        if (dirty != _reportedDirty) {
          _reportedDirty = dirty;
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDirtyChanged?.call(dirty));
        }
        return PopScope(
          canPop: !dirty,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            if (await _confirmDiscard() && context.mounted) {
              setState(() => _load(_saved));
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) Navigator.of(context).maybePop();
              });
            }
          },
          child: BrowserLeaveGuard(
            isDirty: () => _dirty,
            confirm: _confirmDiscard,
            child: SaveShortcut(onSave: _busy ? null : save, child: child!),
          ),
        );
      },
    );
  }
}
