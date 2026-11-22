int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const <Object>[])) _map(e)];

/// Statuses the CourseLive DO owns (SDD §11.1).
const liveStatuses = {'open', 'closing', 'flushing', 'flush_failed'};
const settlingStatuses = {'closing', 'flushing', 'flush_failed'};

/// One choice of a single / multi item. [isCorrect] is null when the viewer may not see the key.
class ActivityOption {
  const ActivityOption({this.id, required this.label, this.isCorrect});

  factory ActivityOption.fromJson(Map<String, dynamic> j) =>
      ActivityOption(id: j['id'] as String?, label: j['label'] as String? ?? '', isCorrect: j['is_correct'] as bool?);

  final String? id;
  final String label;
  final bool? isCorrect;

  Map<String, Object?> toInput() => {'label': label, 'is_correct': isCorrect ?? false};
}

/// `single` / `multi` / `text` (T-QST-02～04).
class ActivityItem {
  const ActivityItem({this.id, required this.type, this.prompt = '', this.maxChars, this.options = const []});

  factory ActivityItem.fromJson(Map<String, dynamic> j) => ActivityItem(
    id: j['id'] as String?,
    type: j['type'] as String? ?? 'single',
    prompt: j['prompt'] as String? ?? '',
    maxChars: _intOrNull(j['max_chars']),
    options: [for (final o in _list(j['options'])) ActivityOption.fromJson(o)],
  );

  final String? id;
  final String type;
  final String prompt;
  final int? maxChars;
  final List<ActivityOption> options;

  bool get isChoice => type == 'single' || type == 'multi';
  bool get hasKey => options.any((o) => o.isCorrect == true);

  Map<String, Object?> toInput() => {
    'type': type,
    'prompt': prompt,
    'max_chars': ?maxChars,
    'options': isChoice ? [for (final o in options) o.toInput()] : const <Object>[],
  };
}

/// `GET /activities/{aid}` (full) or a list row (no items; [itemType] instead).
class Activity {
  const Activity({
    required this.id,
    required this.status,
    this.courseId = '',
    this.folderId,
    this.kind = 'question',
    this.title = '',
    this.anonymous = false,
    this.allowRevise = false,
    this.revealed = false,
    this.showNames = false,
    this.durationSec,
    this.openedAt,
    this.endsAt,
    this.closedAt,
    this.runNo = 1,
    this.rev = 0,
    this.responseCount,
    this.createdAt = 0,
    this.items = const [],
    this.itemType,
  });

  factory Activity.fromJson(Map<String, dynamic> j) {
    final items = [for (final i in _list(j['items'])) ActivityItem.fromJson(i)];
    return Activity(
      id: j['id'] as String,
      courseId: j['course_id'] as String? ?? '',
      folderId: j['folder_id'] as String?,
      kind: j['kind'] as String? ?? 'question',
      title: j['title'] as String? ?? '',
      status: j['status'] as String? ?? 'draft',
      anonymous: j['anonymous'] == true,
      allowRevise: j['allow_revise'] == true,
      revealed: j['revealed'] == true,
      showNames: j['show_names'] == true,
      durationSec: _intOrNull(j['duration_sec']),
      openedAt: _intOrNull(j['opened_at']),
      endsAt: _intOrNull(j['ends_at']),
      closedAt: _intOrNull(j['closed_at']),
      runNo: _int(j['run_no'], 1),
      rev: _int(j['rev']),
      responseCount: _intOrNull(j['response_count']),
      createdAt: _int(j['created_at']),
      items: items,
      itemType: j['item_type'] as String? ?? (items.isEmpty ? null : items.first.type),
    );
  }

  final String id;
  final String courseId;
  final String? folderId;
  final String kind;
  final String title;

  /// draft / ready / scheduled / open / closing / flushing / flush_failed / closed
  final String status;
  final bool anonymous;
  final bool allowRevise;
  final bool revealed;
  final bool showNames;
  final int? durationSec;
  final int? openedAt;
  final int? endsAt;
  final int? closedAt;
  final int runNo;
  final int rev;
  final int? responseCount;
  final int createdAt;
  final List<ActivityItem> items;
  final String? itemType;

  bool get isLive => liveStatuses.contains(status);
  bool get isSettling => settlingStatuses.contains(status);

  /// Content (prompt, options, key, anonymity, timing) is editable only before the first play (T-QST-06).
  bool get contentEditable => status == 'draft' || status == 'ready';
  bool get playable => status == 'ready' || status == 'closed';
  ActivityItem? get item => items.isEmpty ? null : items.first;

  /// Live flags from `PATCH /live` results and `activity.*` events.
  Activity copyWith({
    String? status,
    bool? allowRevise,
    bool? revealed,
    bool? showNames,
    int? endsAt,
    bool clearEndsAt = false,
    int? runNo,
    List<ActivityItem>? items,
  }) => Activity(
    id: id,
    status: status ?? this.status,
    courseId: courseId,
    folderId: folderId,
    kind: kind,
    title: title,
    anonymous: anonymous,
    allowRevise: allowRevise ?? this.allowRevise,
    revealed: revealed ?? this.revealed,
    showNames: showNames ?? this.showNames,
    durationSec: durationSec,
    openedAt: openedAt,
    endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
    closedAt: closedAt,
    runNo: runNo ?? this.runNo,
    rev: rev,
    responseCount: responseCount,
    createdAt: createdAt,
    items: items ?? this.items,
    itemType: itemType,
  );
}

/// What the editor sends (`POST /courses/{cid}/activities`, `PUT /activities/{aid}`).
class ActivityDraft {
  const ActivityDraft({
    required this.item,
    this.title,
    this.folderId,
    this.status = 'ready',
    this.anonymous = false,
    this.allowRevise = false,
    this.durationSec,
  });

  final ActivityItem item;
  final String? title;
  final String? folderId;

  /// draft / ready
  final String status;
  final bool anonymous;
  final bool allowRevise;
  final int? durationSec;

  Map<String, Object?> toJson({bool content = true}) => {
    if (title != null && title!.trim().isNotEmpty) 'title': title!.trim(),
    'folder_id': folderId,
    if (content) ...{
      'status': status,
      'anonymous': anonymous,
      'allow_revise': allowRevise,
      'duration_sec': durationSec,
      'items': [item.toInput()],
    },
  };
}

/// Per-item numbers (T-LIVE-04/05), the same shape from the DO (`stats.update`) and from D1.
class ItemStats {
  const ItemStats({
    required this.itemId,
    this.type = 'single',
    this.answeredCount = 0,
    this.optionCounts = const {},
    this.correctCount,
    this.answeredUserIds,
  });

  factory ItemStats.fromJson(Map<String, dynamic> j) => ItemStats(
    itemId: j['item_id'] as String? ?? '',
    type: j['type'] as String? ?? 'single',
    answeredCount: _int(j['answered_count']),
    optionCounts: {for (final e in _map(j['option_counts']).entries) e.key: _int(e.value)},
    correctCount: _intOrNull(j['correct_count']),
    answeredUserIds: j['answered_user_ids'] is List ? (j['answered_user_ids'] as List<dynamic>).cast<String>() : null,
  );

  final String itemId;
  final String type;
  final int answeredCount;
  final Map<String, int> optionCounts;
  final int? correctCount;

  /// Staff only, named activities only (D-05).
  final List<String>? answeredUserIds;
}

class ActivityStats {
  const ActivityStats({this.answeredCount = 0, this.rosterCount = 0, this.items = const []});

  factory ActivityStats.fromJson(Map<String, dynamic> j) => ActivityStats(
    answeredCount: _int(j['answered_count']),
    rosterCount: _int(j['roster_count']),
    items: [for (final i in _list(j['items'])) ItemStats.fromJson(i)],
  );

  final int answeredCount;
  final int rosterCount;
  final List<ItemStats> items;

  ItemStats? item(String? id) {
    for (final i in items) {
      if (i.itemId == id) return i;
    }
    return items.isEmpty ? null : items.first;
  }
}

/// `{options: [...]}` or `{text: "..."}`.
class Answer {
  const Answer({this.options = const [], this.text});

  factory Answer.fromJson(Object? v) {
    final j = _map(v);
    return Answer(options: j['options'] is List ? (j['options'] as List<dynamic>).cast<String>() : const [], text: j['text'] as String?);
  }

  final List<String> options;
  final String? text;

  Map<String, Object> toJson() => text != null ? {'text': text!} : {'options': options};
}

/// One row of `GET /activities/{aid}/responses` (T-LIVE-06/10). No user for anonymous activities.
class ResponseEntry {
  const ResponseEntry({
    required this.id,
    required this.itemId,
    required this.answer,
    this.isCorrect,
    this.submittedAt = 0,
    this.rev = 1,
    this.userId,
    this.displayName,
  });

  factory ResponseEntry.fromJson(Map<String, dynamic> j) => ResponseEntry(
    id: j['response_id'] as String,
    itemId: j['item_id'] as String? ?? '',
    answer: Answer.fromJson(j['answer']),
    isCorrect: j['is_correct'] as bool?,
    submittedAt: _int(j['submitted_at']),
    rev: _int(j['rev'], 1),
    userId: j['user_id'] as String?,
    displayName: j['display_name'] as String?,
  );

  final String id;
  final String itemId;
  final Answer answer;
  final bool? isCorrect;
  final int submittedAt;
  final int rev;
  final String? userId;
  final String? displayName;
}

/// `GET /activities/{aid}/responses` page plus its source and anonymity.
class ResponsesPage {
  const ResponsesPage({required this.items, this.nextCursor, this.phase = 'open', this.anonymous = false});
  final List<ResponseEntry> items;
  final String? nextCursor;
  final String phase;
  final bool anonymous;
}

/// My accepted answer (`GET /activities/{aid}/my-response`; `is_correct` only after reveal).
class MyAnswer {
  const MyAnswer({required this.itemId, required this.answer, this.rev = 1, this.submittedAt = 0, this.isCorrect});

  factory MyAnswer.fromJson(Map<String, dynamic> j) => MyAnswer(
    itemId: j['item_id'] as String? ?? '',
    answer: Answer.fromJson(j['answer']),
    rev: _int(j['rev'], 1),
    submittedAt: _int(j['submitted_at']),
    isCorrect: j['is_correct'] as bool?,
  );

  final String itemId;
  final Answer answer;
  final int rev;
  final int submittedAt;
  final bool? isCorrect;
}

/// `POST /activities/{aid}/responses` result (SDD §9.3).
class AnswerReceipt {
  const AnswerReceipt({required this.rev, this.acceptedAt = 0, this.endsAt, this.reviseAllowed = false});

  factory AnswerReceipt.fromJson(Map<String, dynamic> j) => AnswerReceipt(
    rev: _int(j['rev'], 1),
    acceptedAt: _int(j['accepted_at']),
    endsAt: _intOrNull(j['ends_at']),
    reviseAllowed: j['revise_allowed'] == true,
  );

  final int rev;
  final int acceptedAt;
  final int? endsAt;
  final bool reviseAllowed;
}
