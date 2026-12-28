import 'package:uuid/uuid.dart';

import '../../shared/uploads/upload_repository.dart' show SignedUrls;

List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// Limits of a set and of one question, as the API checks them (SDD §22.72, `POLICY`).
const questionSetTitleMax = 100;
const questionPromptMax = 5000;
const questionOptionsMax = 20;
const questionOptionMax = 500;
const questionTextKeyMax = 2000;
const questionTextKeyAnswersMax = 20;
const questionChapterMax = 50;

/// One option of a question. [misconception] is not shown while practising; it is kept for the course bank.
class SetOption {
  const SetOption({required this.id, required this.label, this.correct = false, this.misconception, this.mediaFileId});

  factory SetOption.fromJson(Map<String, dynamic> j) => SetOption(
    id: j['id'] as String? ?? '',
    label: j['label'] as String? ?? '',
    correct: j['is_correct'] == true,
    misconception: j['misconception'] as String?,
    mediaFileId: j['media_file_id'] as String?,
  );

  /// A new option.
  SetOption.blank() : this(id: const Uuid().v4(), label: '');

  final String id;
  final String label;
  final bool correct;
  final String? misconception;

  /// The picture (a `set_media` file of the person's own).
  final String? mediaFileId;

  SetOption copyWith({String? label, bool? correct}) => SetOption(
    id: id,
    label: label ?? this.label,
    correct: correct ?? this.correct,
    misconception: misconception,
    mediaFileId: mediaFileId,
  );

  /// With another picture, or none.
  SetOption withMedia(String? fileId) =>
      SetOption(id: id, label: label, correct: correct, misconception: misconception, mediaFileId: fileId);

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'is_correct': correct,
    'misconception': misconception,
    'media_file_id': mediaFileId,
  };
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
    this.mediaFileId,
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
    mediaFileId: j['media_file_id'] as String?,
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

  /// The part of the set it belongs to.
  final String? chapter;
  final String? mediaFileId;

  /// [chapter], with none and an empty one the same.
  String? get part => chapter == null || chapter!.isEmpty ? null : chapter;

  /// The pictures a copy into a course makes: one for each file as a question picture and one as an option picture.
  Set<(bool, String)> get pictures => {
    if (mediaFileId case final f?) (false, f),
    for (final o in options)
      if (o.mediaFileId case final f?) (true, f),
  };

  SetItem inChapter(String? name) => SetItem(
    id: id,
    type: type,
    prompt: prompt,
    options: options,
    allowOther: allowOther,
    correctText: correctText,
    tags: tags,
    chapter: name,
    mediaFileId: mediaFileId,
  );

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
    'media_file_id': mediaFileId,
  };
}

/// One part of a set: the questions with the same chapter, [name] null for those with none.
typedef SetPart = ({String? name, List<SetItem> items});

/// The parts of a set in the order they first appear; a set without chapters is one part. Questions of a part stand
/// together even when others were added between them.
List<SetPart> setParts(List<SetItem> items) {
  final parts = <String?, List<SetItem>>{};
  for (final i in items) {
    (parts[i.part] ??= []).add(i);
  }
  return [for (final e in parts.entries) (name: e.key, items: e.value)];
}

/// The order the questions are numbered and practised in.
List<SetItem> partOrder(List<SetItem> items) => [for (final p in setParts(items)) ...p.items];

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

/// One finished round of practice (SDD §22.99). The [id] is made here, so that sending it again does not count it twice.
class PracticeRound {
  const PracticeRound({
    required this.id,
    required this.at,
    required this.scored,
    required this.right,
    this.onlyWrong = false,
    this.viaAi = false,
  });

  factory PracticeRound.fromJson(Map<String, dynamic> j) => PracticeRound(
    id: j['id'] as String,
    at: _int(j['at']),
    scored: _int(j['scored']),
    right: _int(j['right']),
    onlyWrong: j['only_wrong'] == true,
    viaAi: j['via'] == 'mcp',
  );

  final String id;
  final int at;

  /// Questions with a result, and how many of them were right.
  final int scored;
  final int right;

  /// Only questions answered wrong before were asked.
  final bool onlyWrong;

  /// Recorded by an AI tool, which only the server says.
  final bool viaAi;

  int get percent => scored == 0 ? 0 : (right * 100 / scored).round();

  Map<String, Object?> toJson() => {'id': id, 'at': at, 'scored': scored, 'right': right, 'only_wrong': onlyWrong};
}

/// [history] with [rounds] in it, newest first; one that is there already stays.
List<PracticeRound> mergeHistory(List<PracticeRound> history, List<PracticeRound> rounds) {
  final known = {for (final r in history) r.id};
  return [
    ...history,
    for (final r in rounds)
      if (!known.contains(r.id)) r,
  ]..sort((a, b) => b.at.compareTo(a.at));
}

/// A row of `GET /me/question-sets`.
class QuestionSetSummary {
  const QuestionSetSummary({required this.id, required this.title, this.itemCount = 0, this.rev = 0, this.updatedAt = 0, this.clearAt});

  factory QuestionSetSummary.fromJson(Map<String, dynamic> j) => QuestionSetSummary(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    itemCount: _int(j['item_count']),
    rev: _int(j['rev']),
    updatedAt: _int(j['updated_at']),
    clearAt: (j['clear_at'] as num?)?.toInt(),
  );

  final String id;
  final String title;
  final int itemCount;
  final int rev;
  final int updatedAt;

  /// When the set is removed for not having been opened (epoch ms); null while it is not about to be.
  final int? clearAt;
}

/// `GET /me/question-sets/{id}`.
class QuestionSet {
  const QuestionSet({
    required this.meta,
    this.items = const [],
    this.progress = const {},
    this.history = const [],
    this.shareToken,
    this.pictures = const SignedUrls(),
  });

  factory QuestionSet.fromJson(Map<String, dynamic> j) => QuestionSet(
    meta: QuestionSetSummary.fromJson(j),
    items: itemsFromJson(j['items']),
    progress: {
      for (final e in ((j['progress'] as Map?) ?? const {}).entries)
        if (e.value is Map) '${e.key}': ItemProgress.fromJson((e.value as Map).cast<String, dynamic>()),
    },
    history: [for (final r in _list(j['history'])) PracticeRound.fromJson(r)],
    shareToken: (j['share'] as Map?)?['token'] as String?,
    pictures: SignedUrls.fromJson(j['pictures']),
  );

  static List<SetItem> itemsFromJson(Object? v) => [for (final i in _list(v)) SetItem.fromJson(i)];

  final QuestionSetSummary meta;
  final List<SetItem> items;
  final SetProgress progress;

  /// The latest rounds of practice, newest first.
  final List<PracticeRound> history;

  /// The secret of the share link (SDD §22.82); null while the set is not shared.
  final String? shareToken;

  /// Where its first pictures are, only as it was read: they end after minutes.
  final SignedUrls pictures;

  QuestionSet copyWith({QuestionSetSummary? meta, List<SetItem>? items, SetProgress? progress, List<PracticeRound>? history}) =>
      QuestionSet(
        meta: meta ?? this.meta,
        items: items ?? this.items,
        progress: progress ?? this.progress,
        history: history ?? this.history,
        shareToken: shareToken,
      );

  QuestionSet withShare(String? token) => QuestionSet(meta: meta, items: items, progress: progress, history: history, shareToken: token);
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
    this.pictures = const SignedUrls(),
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
      pictures: SignedUrls.fromJson(j['pictures']),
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

  /// As in [QuestionSet.pictures].
  final SignedUrls pictures;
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
