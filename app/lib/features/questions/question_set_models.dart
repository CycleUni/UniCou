import 'package:uuid/uuid.dart';

List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// Limits of a set and of one question, as the API checks them (SDD §22.72, `POLICY`).
const questionSetTitleMax = 100;
const questionSetMaxItems = 200;
const questionPromptMax = 5000;
const questionOptionsMax = 20;
const questionOptionMax = 500;
const questionTextKeyMax = 2000;
const questionTextKeyAnswersMax = 20;

/// One option of a question. [misconception] is not shown while practising; it is kept for the course bank.
class SetOption {
  const SetOption({required this.id, required this.label, this.correct = false, this.misconception});

  factory SetOption.fromJson(Map<String, dynamic> j) => SetOption(
    id: j['id'] as String? ?? '',
    label: j['label'] as String? ?? '',
    correct: j['is_correct'] == true,
    misconception: j['misconception'] as String?,
  );

  /// A new option.
  SetOption.blank() : this(id: const Uuid().v4(), label: '');

  final String id;
  final String label;
  final bool correct;
  final String? misconception;

  SetOption copyWith({String? label, bool? correct}) =>
      SetOption(id: id, label: label ?? this.label, correct: correct ?? this.correct, misconception: misconception);

  Map<String, Object?> toJson() => {'id': id, 'label': label, 'is_correct': correct, 'misconception': misconception};
}

/// One question of a set (SDD §22.72). Every field is sent back on an edit: `items` replaces the whole set.
class SetItem {
  const SetItem({
    required this.id,
    required this.type,
    required this.prompt,
    this.options = const [],
    this.allowOther = false,
    this.correctText,
    this.tags = const [],
    this.chapter,
  });

  factory SetItem.fromJson(Map<String, dynamic> j) => SetItem(
    id: j['id'] as String? ?? '',
    type: j['type'] as String? ?? 'single',
    prompt: j['prompt'] as String? ?? '',
    options: [for (final o in _list(j['options'])) SetOption.fromJson(o)],
    allowOther: j['allow_other'] == true,
    correctText: j['correct_text'] as String?,
    tags: [for (final t in (j['tags'] as List<dynamic>? ?? const [])) '$t'],
    chapter: j['chapter'] as String?,
  );

  final String id;

  /// single / multi / text.
  final String type;
  final String prompt;
  final List<SetOption> options;
  final bool allowOther;

  /// Accepted answers of a text question, one per line; null = the person marks it themselves.
  final String? correctText;
  final List<String> tags;
  final String? chapter;

  bool get isText => type == 'text';

  Set<String> get correctIds => {
    for (final o in options)
      if (o.correct) o.id,
  };

  List<String> get acceptedAnswers => [
    for (final l in (correctText ?? '').split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  /// A choice question without a right option (a poll): practised, never scored.
  bool get isUnscored => !isText && correctIds.isEmpty;

  /// Whether [picked] is exactly the right answer; null = not scored.
  bool? checkOptions(Set<String> picked) {
    final key = correctIds;
    return key.isEmpty ? null : key.length == picked.length && key.containsAll(picked);
  }

  /// The exam's own rule for keyed text (SDD §22.31): one of the accepted answers, ignoring letter case and spaces at
  /// both ends; null = no accepted answers. (The server also folds combining accents, which Dart cannot do by itself:
  /// the person can still mark such an answer right.)
  bool? checkText(String answer) {
    final accepted = acceptedAnswers;
    final a = answer.trim().toLowerCase();
    return accepted.isEmpty ? null : accepted.any((k) => k.toLowerCase() == a);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'prompt': prompt,
    'options': [for (final o in options) o.toJson()],
    'allow_other': allowOther,
    'correct_text': correctText,
    'tags': tags,
    'chapter': chapter,
  };
}

/// The latest result of one question.
class ItemProgress {
  const ItemProgress({required this.lastCorrect, required this.wrongCount, required this.at});

  factory ItemProgress.fromJson(Map<String, dynamic> j) =>
      ItemProgress(lastCorrect: j['last_correct'] == true, wrongCount: _int(j['wrong_count']), at: _int(j['at']));

  final bool lastCorrect;
  final int wrongCount;
  final int at;

  Map<String, Object?> toJson() => {'last_correct': lastCorrect, 'wrong_count': wrongCount, 'at': at};
}

typedef SetProgress = Map<String, ItemProgress>;

/// The whole map to send after a practice session: [loaded] with [outcomes] on top. Questions no longer in the set
/// are dropped (the server keeps at most as many as a set can hold).
SetProgress mergeProgress(SetProgress loaded, Map<String, bool> outcomes, {required Iterable<SetItem> items, required int at}) {
  final out = <String, ItemProgress>{};
  for (final i in items) {
    final before = loaded[i.id];
    final right = outcomes[i.id];
    if (right == null) {
      if (before != null) out[i.id] = before;
      continue;
    }
    final wrong = (before?.wrongCount ?? 0) + (right ? 0 : 1);
    out[i.id] = ItemProgress(lastCorrect: right, wrongCount: wrong > 9999 ? 9999 : wrong, at: at);
  }
  return out;
}

/// A row of `GET /me/question-sets`.
class QuestionSetSummary {
  const QuestionSetSummary({required this.id, required this.title, this.itemCount = 0, this.rev = 0, this.updatedAt = 0});

  factory QuestionSetSummary.fromJson(Map<String, dynamic> j) => QuestionSetSummary(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    itemCount: _int(j['item_count']),
    rev: _int(j['rev']),
    updatedAt: _int(j['updated_at']),
  );

  final String id;
  final String title;
  final int itemCount;
  final int rev;
  final int updatedAt;
}

/// `GET /me/question-sets/{id}`.
class QuestionSet {
  const QuestionSet({required this.meta, this.items = const [], this.progress = const {}, this.shareToken});

  factory QuestionSet.fromJson(Map<String, dynamic> j) => QuestionSet(
    meta: QuestionSetSummary.fromJson(j),
    items: itemsFromJson(j['items']),
    progress: {
      for (final e in ((j['progress'] as Map?) ?? const {}).entries)
        if (e.value is Map) '${e.key}': ItemProgress.fromJson((e.value as Map).cast<String, dynamic>()),
    },
    shareToken: (j['share'] as Map?)?['token'] as String?,
  );

  static List<SetItem> itemsFromJson(Object? v) => [for (final i in _list(v)) SetItem.fromJson(i)];

  final QuestionSetSummary meta;
  final List<SetItem> items;
  final SetProgress progress;

  /// The secret of the share link (SDD §22.82); null while the set is not shared.
  final String? shareToken;

  /// Questions whose latest result was wrong.
  List<SetItem> get wrongItems => [
    for (final i in items)
      if (progress[i.id]?.lastCorrect == false) i,
  ];

  QuestionSet copyWith({QuestionSetSummary? meta, List<SetItem>? items, SetProgress? progress}) =>
      QuestionSet(meta: meta ?? this.meta, items: items ?? this.items, progress: progress ?? this.progress, shareToken: shareToken);

  QuestionSet withShare(String? token) => QuestionSet(meta: meta, items: items, progress: progress, shareToken: token);
}

/// `POST /shared-question-sets/open`: a set behind its share link, without the answers.
class SharedSet {
  const SharedSet({
    required this.id,
    this.mine = false,
    this.title = '',
    this.ownerId = '',
    this.ownerName = '',
    this.items = const [],
    this.answered = const {},
  });

  factory SharedSet.fromJson(Map<String, dynamic> j) {
    final owner = (j['owner'] as Map?) ?? const {};
    return SharedSet(
      id: j['id'] as String,
      mine: j['mine'] == true,
      title: j['title'] as String? ?? '',
      ownerId: owner['id'] as String? ?? '',
      ownerName: owner['display_name'] as String? ?? '',
      items: QuestionSet.itemsFromJson(j['items']),
      answered: {
        for (final i in _list(j['items']))
          if (i['has_answer'] == true) '${i['id']}',
      },
    );
  }

  final String id;

  /// The viewer's own link: nothing else is told, the set itself has it all.
  final bool mine;
  final String title;
  final String ownerId;
  final String ownerName;

  /// Their right options and accepted answers are empty here whatever the set has; see [answered].
  final List<SetItem> items;

  /// Ids of the questions whose answer comes with a copy.
  final Set<String> answered;
}

/// `POST /me/question-sets/{id}/add-to-course`.
class AddToCourseResult {
  const AddToCourseResult({required this.created, this.textKeysDropped = 0});

  factory AddToCourseResult.fromJson(Map<String, dynamic> j) =>
      AddToCourseResult(created: _int(j['created']), textKeysDropped: _int(j['text_keys_dropped']));

  final int created;

  /// Text questions whose accepted answers did not come along (only exams keep them).
  final int textKeysDropped;
}
