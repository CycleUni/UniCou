import '../exam/early_score.dart';
import '../peer/peer_models.dart';
import '../question_types/hotspot.dart';
import '../question_types/item_types.dart';
import '../question_types/ordering.dart';

int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const <Object>[])) _map(e)];

/// Statuses the CourseLive DO owns (SDD §11.1).
const liveStatuses = {'open', 'closing', 'flushing', 'flush_failed'};
const settlingStatuses = {'closing', 'flushing', 'flush_failed'};

/// One choice of a single / multi item. [isCorrect] is null when the viewer may not see the key.
class ActivityOption {
  const ActivityOption({this.id, required this.label, this.isCorrect, this.mediaFileId, this.misconception});

  factory ActivityOption.fromJson(Map<String, dynamic> j) => ActivityOption(
    id: j['id'] as String?,
    label: j['label'] as String? ?? '',
    isCorrect: j['is_correct'] as bool?,
    mediaFileId: j['media_file_id'] as String?,
    misconception: j['misconception'] as String?,
  );

  final String? id;
  final String label;
  final bool? isCorrect;

  /// T-QST-10: an `option_media` upload shown with the option.
  final String? mediaFileId;

  /// SDD §22.41.1: what picking this wrong option suggests the student misunderstood. Staff only (never sent to
  /// students).
  final String? misconception;

  Map<String, Object?> toInput() => {
    'label': label,
    'is_correct': isCorrect ?? false,
    'media_file_id': ?mediaFileId,
    if (misconception != null && misconception!.isNotEmpty) 'misconception': misconception,
  };
}

/// `single` / `multi` / `text` / `image` (T-QST-02～04, T-QST-08).
/// Whether [title] says nothing [prompt] does not: the server names an untitled question after the start of its prompt.
/// In the name of a numeric question a "?" stands for each value (`{{c}}`, or the number this student got).
bool titleRepeatsPrompt(String title, String prompt) {
  final t = title.trim();
  if (t.isEmpty) return false;
  if (prompt.trim().startsWith(t)) return true;
  return t.contains('?') &&
      RegExp(t.split('?').map(RegExp.escape).join(r'(?:\?|\{\{\s*\w+\s*\}\}|-?\d+(?:\.\d+)?)')).matchAsPrefix(prompt.trim()) != null;
}

class ActivityItem {
  const ActivityItem({
    this.id,
    required this.type,
    this.prompt = '',
    this.maxChars,
    this.options = const [],
    this.requireImage = false,
    this.mediaFileId,
    this.points,
    this.explanationFileId,
    this.allowOther = false,
    this.correctText,
    this.drawGroup,
    this.section,
    this.teacherNote,
    this.hotspot,
    this.numeric,
    this.expected,
    this.pendingValues = false,
    this.cards = const [],
    this.ordering,
  });

  factory ActivityItem.fromJson(Map<String, dynamic> j) => ActivityItem(
    id: j['id'] as String?,
    type: j['type'] as String? ?? 'single',
    prompt: j['prompt'] as String? ?? '',
    maxChars: _intOrNull(j['max_chars']),
    options: [for (final o in _list(j['options'])) ActivityOption.fromJson(o)],
    requireImage: j['require_image'] == true,
    mediaFileId: j['media_file_id'] as String?,
    points: _doubleOrNull(j['points']),
    explanationFileId: j['explanation_file_id'] as String?,
    allowOther: j['allow_other'] == true,
    correctText: j['correct_text'] as String?,
    drawGroup: j['draw_group'] as String?,
    section: j['section'] as String?,
    teacherNote: j['teacher_note'] as String?,
    hotspot: HotspotSpec.fromJson(j['hotspot']),
    numeric: j['numeric'] as Map<String, dynamic>?,
    expected: _doubleOrNull(j['expected']),
    pendingValues: j['pending_values'] == true,
    cards: OrderingStep.listFromJson(j['cards']),
    ordering: OrderingSpec.fromJson(j['ordering']),
  );

  final String? id;
  final String type;
  final String prompt;
  final int? maxChars;
  final List<ActivityOption> options;

  /// T-QST-08: the answer is an uploaded image plus an optional note (`image`, or `text` + this flag).
  final bool requireImage;

  /// T-QST-10: an `item_media` upload shown with the prompt.
  final String? mediaFileId;

  /// Exam (T-EXAM-01): points of this item (≤ 2 decimals) and the `explanation` upload (S-EXAM-02; null for
  /// students before reveal).
  final double? points;
  final String? explanationFileId;

  /// T-QST-13: a single-choice item also offers "Other" with a free answer (never counted correct).
  final bool allowOther;

  /// T-EXAM-07: accepted answers of an exam text item, one per line (null = graded by hand; null for students
  /// before reveal).
  final String? correctText;

  /// T-EXAM-13: the draw group this exam item belongs to (a key of [ExamSettings.drawGroups]); null = every
  /// student gets it. Staff only.
  final String? drawGroup;

  /// SDD §22.96: heading of the part of an exam or set this item belongs to; null = outside any part.
  final String? section;

  /// SDD §22.56.1: what an imported file said about the answer. Staff only (never sent to students).
  final String? teacherNote;

  /// P1-5: the correct regions (the key: null for students before reveal).
  final HotspotSpec? hotspot;

  bool get isHotspot => type == 'hotspot';

  /// P1-6: the definition of a numeric item (staff only).
  final Map<String, dynamic>? numeric;

  /// P1-6: the right answer for my own values (students, once the key shows).
  final double? expected;

  /// P1-6: the prompt is still the template; my version comes from `GET /activities/{aid}`.
  final bool pendingValues;
  bool get isNumeric => type == 'numeric';

  /// P1-31: the shuffled cards everyone sees, and the correct order (null for students before reveal).
  final List<OrderingStep> cards;
  final OrderingSpec? ordering;
  bool get isOrdering => type == 'ordering';

  /// A type added after this App was built.
  bool get isUnsupported => !knownItemTypes.contains(type);

  /// Accepted answers of [correctText].
  List<String> get textKeyAnswers => textKeyLines(correctText);

  /// An exam text item scored by its key (T-EXAM-07); the teacher may still override by hand.
  bool get isKeyedText => type == 'text' && !requireImage && textKeyAnswers.isNotEmpty;

  /// Graded by hand in an exam (T-EXAM-05); choice items are scored automatically. Keyed text items are listed
  /// too: scored automatically, overridable by hand.
  bool get isManual => type == 'text' || type == 'image';

  bool get isChoice => type == 'single' || type == 'multi';

  /// Has a right answer to show to the class (choices, a spot, a number, an order).
  bool get canReveal => isChoice || isHotspot || isNumeric || isOrdering;
  bool get hasKey => options.any((o) => o.isCorrect == true);

  /// Has a key that a results screen marks before answering ends (an ordering's is read afterwards).
  bool get keyed => hasKey || isNumeric || (hotspot?.regions.isNotEmpty ?? false);

  /// Answered with `{file_id, note?}`.
  bool get isImage => type == 'image' || (type == 'text' && requireImage);

  Map<String, Object?> toInput() => {
    'type': type,
    'prompt': prompt,
    'max_chars': ?maxChars,
    'options': isChoice ? [for (final o in options) o.toInput()] : const <Object>[],
    if (type == 'text' && requireImage) 'require_image': true,
    'media_file_id': ?mediaFileId,
    'points': ?points,
    'explanation_file_id': ?explanationFileId,
    if (type == 'single' && allowOther) 'allow_other': true,
    if (type == 'text' && !requireImage && textKeyAnswers.isNotEmpty) 'correct_text': textKeyAnswers.join('\n'),
    'draw_group': ?drawGroup,
    'teacher_note': ?teacherNote,
    if (isHotspot) 'hotspot': ?hotspot?.toJson(),
    if (isNumeric) 'numeric': ?numeric,
    if (isOrdering) 'ordering': ?ordering?.toJson(),
  };
}

/// T-EXAM-07: the lines of a text key, each trimmed, blank lines dropped (as the server stores it).
List<String> textKeyLines(String? key) => [
  for (final l in (key ?? '').split('\n'))
    if (l.trim().isNotEmpty) l.trim(),
];

/// The group a student answers for (S-LIVE-08; D-14 snapshot of the run).
class MyGroup {
  const MyGroup({required this.id, required this.name});

  static MyGroup? fromJson(Object? v) {
    if (v is! Map) return null;
    return MyGroup(id: v['group_id'] as String? ?? '', name: v['group_name'] as String? ?? '');
  }

  final String id;
  final String name;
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
    this.scheduledOpenAt,
    this.scheduledCloseAt,
    this.runNo = 1,
    this.rev = 0,
    this.responseCount,
    this.submissionCount,
    this.createdAt = 0,
    this.items = const [],
    this.itemType,
    this.answerMode = 'individual',
    this.itemCount,
    this.myGroup,
    this.hasMyGroup = false,
    this.peer,
    this.exam,
    this.totalPoints,
    this.orderSeed,
    this.mySubmission,
    this.tags = const [],
    this.itemsPerStudent,
    this.myWindow,
    this.myEndsAt,
    this.endedReason,
    this.resultsPending = false,
    this.imagesExpireAt,
    this.imagesExpired = false,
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
      scheduledOpenAt: _intOrNull(j['scheduled_open_at']),
      scheduledCloseAt: _intOrNull(j['scheduled_close_at']),
      runNo: _int(j['run_no'], 1),
      rev: _int(j['rev']),
      responseCount: _intOrNull(j['response_count']),
      submissionCount: _intOrNull(j['submission_count']),
      createdAt: _int(j['created_at']),
      items: items,
      itemType: j['item_type'] as String? ?? (items.isEmpty ? null : items.first.type),
      answerMode: j['answer_mode'] as String? ?? 'individual',
      itemCount: _intOrNull(j['item_count']) ?? (items.isEmpty ? null : items.length),
      myGroup: MyGroup.fromJson(j['my_group']),
      hasMyGroup: j.containsKey('my_group'),
      peer: j['peer'] is Map ? PeerSettings.fromJson(Map<String, dynamic>.from(j['peer'] as Map)) : null,
      exam: j['exam'] is Map ? ExamSettings.fromJson(_map(j['exam'])) : null,
      totalPoints: _doubleOrNull(j['total_points']),
      orderSeed: _intOrNull(j['order_seed']),
      mySubmission: j['my_submission'] is Map ? MySubmission.fromJson(_map(j['my_submission'])) : null,
      itemsPerStudent: _intOrNull(j['items_per_student']),
      myWindow: j['my_window'] is Map ? MyExamWindow.fromJson(_map(j['my_window'])) : null,
      myEndsAt: _intOrNull(j['my_ends_at']),
      endedReason: j['ended_reason'] as String?,
      resultsPending: j['results_pending'] == true,
      imagesExpireAt: _intOrNull(j['images_expire_at']),
      imagesExpired: j['images_expired'] == true,
      tags: j['tags'] is List
          ? [
              for (final t in j['tags'] as List<dynamic>)
                if (t is String) t,
            ]
          : const [],
    );
  }

  /// Free tags (staff only; set by the question import, SDD §22.27).
  final List<String> tags;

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

  /// T-LIVE-14: when a `scheduled` activity plays itself (epoch ms; staff only) and when it stops, if set.
  final int? scheduledOpenAt;
  final int? scheduledCloseAt;
  final int runNo;
  final int rev;

  /// Staff only. Answer rows of the current run: one per item per respondent, so a paper counts each student
  /// once per question.
  final int? responseCount;

  /// Staff only. Respondents of the current run (a student, or a group for group answers; a peer review's
  /// reviewers): what "n 人作答" means.
  final int? submissionCount;
  final int createdAt;
  final List<ActivityItem> items;
  final String? itemType;

  /// `individual` / `group` (T-QST-09).
  final String answerMode;
  final int? itemCount;

  /// Student copy of a group activity: my group in this run (null: in none).
  final MyGroup? myGroup;
  final bool hasMyGroup;

  bool get isGroup => answerMode == 'group';

  /// M5-F05: mode and criteria of a peer review (T-PEER-01/02); students also get their group.
  final PeerSettings? peer;
  bool get isPeer => kind == 'peer';

  /// A kind added after this App was built.
  bool get isUnsupported => !knownActivityKinds.contains(kind);

  /// Exam extras (M5-F04): settings and Σ points; for a student also the stable order seed and the paper.
  final ExamSettings? exam;
  final double? totalPoints;
  final int? orderSeed;
  final MySubmission? mySubmission;

  /// T-EXAM-13: items each student answers (fixed items + Σ pick); every item without draw groups.
  final int? itemsPerStudent;

  /// T-EXAM-14 (student copy of an exam): my individual window — state, deadline, make-up start, extra time —
  /// and my deadline (`my_ends_at`, null = no countdown). Absent without a window.
  final MyExamWindow? myWindow;
  final int? myEndsAt;

  /// Student copy of an exam: `time_up` when my time is over while others may still write (SDD §22.32.3).
  final String? endedReason;

  /// Student copy of an ended exam: results are not out yet.
  final bool resultsPending;

  /// Staff, a closed activity that takes photo answers: when the pictures are deleted, and whether they are (SDD §12.6).
  final int? imagesExpireAt;
  final bool imagesExpired;

  /// My time is over while the exam itself still runs (extension phase or make-up of others).
  bool get timeUpForMe => endedReason == 'time_up';

  /// T-EXAM-01 scored exam (several items, handed in whole).
  bool get isExam => kind == 'exam';

  /// Several items answered together (question set or exam).
  bool get isMultiItem => isSet || isExam;

  /// T-QST-11 question set: several items answered and submitted together.
  bool get isSet => kind == 'set';
  bool get isQuick => kind == 'quick';

  bool get isLive => liveStatuses.contains(status);
  bool get isSettling => settlingStatuses.contains(status);

  /// Content (prompt, options, key, anonymity, timing) is editable only before the first play (T-QST-06).
  bool get contentEditable => status == 'draft' || status == 'ready';

  /// The questions themselves are fixed once played, also after a reset (earlier answers still point at them).
  bool get itemsFrozen => !contentEditable || runNo > 1;
  bool get playable => status == 'ready' || status == 'closed';
  bool get isScheduled => status == 'scheduled';
  ActivityItem? get item => items.isEmpty ? null : items.first;

  /// Live flags from `PATCH /live` results and `activity.*` events.
  Activity withImagesKept(int until) => copyWith(imagesExpireAt: until);

  Activity copyWith({
    int? imagesExpireAt,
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
    scheduledOpenAt: scheduledOpenAt,
    scheduledCloseAt: scheduledCloseAt,
    runNo: runNo ?? this.runNo,
    rev: rev,
    responseCount: responseCount,
    submissionCount: submissionCount,
    createdAt: createdAt,
    items: items ?? this.items,
    itemType: itemType,
    answerMode: answerMode,
    itemCount: itemCount,
    myGroup: myGroup,
    hasMyGroup: hasMyGroup,
    peer: peer,
    exam: exam,
    totalPoints: totalPoints,
    orderSeed: orderSeed,
    mySubmission: mySubmission,
    tags: tags,
    itemsPerStudent: itemsPerStudent,
    myWindow: myWindow,
    myEndsAt: myEndsAt,
    endedReason: endedReason,
    resultsPending: resultsPending,
    imagesExpireAt: imagesExpireAt ?? this.imagesExpireAt,
    imagesExpired: imagesExpired,
  );
}

/// `my_window` of a student's exam (SDD §22.32.12): `class` / `extended` / `makeup` / `pending` / `ended`, the
/// deadline (null = none), the make-up start and the extension in seconds ("includes an N-minute extension"; the GET has it, the WS
/// copy does not).
class MyExamWindow {
  const MyExamWindow({required this.state, this.endsAt, this.startsAt, this.extraSec});

  factory MyExamWindow.fromJson(Map<String, dynamic> j) => MyExamWindow(
    state: j['state'] as String? ?? 'class',
    endsAt: _intOrNull(j['ends_at']),
    startsAt: _intOrNull(j['starts_at']),
    extraSec: _intOrNull(j['extra_sec']),
  );

  final String state;
  final int? endsAt;
  final int? startsAt;
  final int? extraSec;

  bool get pending => state == 'pending';
  bool get makeup => state == 'makeup';
}

/// What the editor sends (`POST /courses/{cid}/activities`, `PUT /activities/{aid}`).
class ActivityDraft {
  const ActivityDraft({
    required this.items,
    this.kind = 'question',
    this.answerMode,
    this.title,
    this.folderId,
    this.status = 'ready',
    this.anonymous = false,
    this.allowRevise = false,
    this.durationSec,
    this.exam,
  });

  /// A stored activity as it is, with [status] and the exam settings changed where given.
  factory ActivityDraft.of(Activity a, {String? status, ExamSettings? exam}) => ActivityDraft(
    kind: a.kind,
    title: a.title,
    folderId: a.folderId,
    status: status ?? a.status,
    answerMode: a.answerMode,
    anonymous: a.anonymous,
    allowRevise: a.allowRevise && !a.isExam,
    durationSec: a.durationSec,
    items: a.items,
    exam: exam ?? a.exam,
  );

  final List<ActivityItem> items;

  /// Exam settings (kind `exam` only).
  final ExamSettings? exam;

  /// `question` / `set` (only sent on create).
  final String kind;

  /// null: leave as is (individual for a new one).
  final String? answerMode;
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
      'answer_mode': ?answerMode,
      'anonymous': anonymous,
      'allow_revise': allowRevise,
      'duration_sec': durationSec,
      'items': [
        for (final i in items)
          // Always said where there can be parts, also none: left out of every item, the server keeps the stored ones for an App
          // that does not know them (SDD §22.96).
          {...i.toInput(), if (kind == 'exam' || kind == 'set') 'section': i.section},
      ],
      'exam': ?exam?.toJson(),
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
    this.otherCount,
    this.correctCount,
    this.answeredUserIds,
    this.answeredGroupIds,
    this.points = const [],
    this.ordering,
  });

  factory ItemStats.fromJson(Map<String, dynamic> j) => ItemStats(
    itemId: j['item_id'] as String? ?? '',
    type: j['type'] as String? ?? 'single',
    answeredCount: _int(j['answered_count']),
    optionCounts: {for (final e in _map(j['option_counts']).entries) e.key: _int(e.value)},
    otherCount: _intOrNull(j['other_count']),
    correctCount: _intOrNull(j['correct_count']),
    answeredUserIds: j['answered_user_ids'] is List ? (j['answered_user_ids'] as List<dynamic>).cast<String>() : null,
    answeredGroupIds: j['answered_group_ids'] is List ? (j['answered_group_ids'] as List<dynamic>).cast<String>() : null,
    points: [
      for (final p in (j['points'] is List ? j['points'] as List<dynamic> : const <dynamic>[]))
        if (p is List && p.length == 2) (x: (p[0] as num).toDouble(), y: (p[1] as num).toDouble()),
    ],
    ordering: OrderingDiagnosis.fromJson(j['ordering']),
  );

  final String itemId;
  final String type;
  final int answeredCount;
  final Map<String, int> optionCounts;

  /// T-QST-13: answers that chose "Other" (items that allow it only).
  final int? otherCount;
  final int? correctCount;

  /// Staff only, named activities only (D-05).
  final List<String>? answeredUserIds;

  /// Group activities: the groups that answered (staff, named only).
  final List<String>? answeredGroupIds;

  /// P1-5: where people tapped on a hotspot item (no names).
  final List<TapPoint> points;

  /// P1-31: the class's diagnosis, once answering has stopped.
  final OrderingDiagnosis? ordering;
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
    // A single question's only item; a set or exam never borrows another item's counts.
    return items.length == 1 || id == null ? (items.isEmpty ? null : items.first) : null;
  }
}

/// `{options: [...]}`, `{text: "..."}`, an image `{file_id, note?}` (S-LIVE-07) or "Other" `{other}` (T-QST-13;
/// read back as `{options: [], other}`).
class Answer {
  const Answer({
    this.options = const [],
    this.text,
    this.fileId,
    this.note,
    this.fileUrl,
    this.fileExpired = false,
    this.other,
    this.point,
    this.number,
    this.vars = const {},
    this.order,
    this.unsure,
  });

  factory Answer.fromJson(Object? v) {
    final j = _map(v);
    return Answer(
      options: j['options'] is List ? (j['options'] as List<dynamic>).cast<String>() : const [],
      text: j['text'] as String?,
      fileId: j['file_id'] as String?,
      note: j['note'] as String?,
      fileUrl: j['file_url'] as String?,
      fileExpired: j['file_expired'] == true,
      other: j['other'] as String?,
      number: _doubleOrNull(j['number']),
      vars: j['vars'] is Map ? Map<String, num>.from(j['vars'] as Map) : const {},
      order: j['order'] is List ? (j['order'] as List<dynamic>).cast<String>() : null,
      unsure: j['unsure'] as String?,
      point: switch (j['point']) {
        {'x': final num x, 'y': final num y} => (x: x.toDouble(), y: y.toDouble()),
        _ => null,
      },
    );
  }

  final List<String> options;
  final String? text;
  final String? fileId;
  final String? note;

  /// 5-minute signed `/api/v1/files/{fid}?t=…` for the viewer (output only).
  final String? fileUrl;

  /// The picture passed its retention period and was deleted (SDD §12.6); the note stays.
  final bool fileExpired;

  bool get isImage => fileId != null;

  /// T-QST-13: the free answer of a single-choice "Other".
  final String? other;
  bool get isOther => other != null;

  /// P1-5: where on the picture.
  final TapPoint? point;

  /// P1-6: the number answered, and the values it was marked with (output only).
  final double? number;
  final Map<String, num> vars;

  /// P1-31: the step ids in the student's order, and the one they are least sure about.
  final List<String>? order;
  final String? unsure;

  Map<String, Object> toJson() {
    if (order != null) return {'order': order!, 'unsure': ?unsure};
    if (number != null) return {'number': number!};
    if (point != null) {
      return {
        'point': {'x': point!.x, 'y': point!.y},
      };
    }
    if (other != null) return {'other': other!};
    if (fileId != null) return {'file_id': fileId!, if (note != null && note!.isNotEmpty) 'note': note!};
    return text != null ? {'text': text!} : {'options': options};
  }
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
    this.groupId,
    this.groupName,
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
    groupId: j['group_id'] as String?,
    groupName: j['group_name'] as String?,
  );

  final String id;
  final String itemId;
  final Answer answer;
  final bool? isCorrect;
  final int submittedAt;
  final int rev;
  final String? userId;
  final String? displayName;

  /// Named group activities: which group the answer is for.
  final String? groupId;
  final String? groupName;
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
  const MyAnswer({
    required this.itemId,
    required this.answer,
    this.rev = 1,
    this.submittedAt = 0,
    this.isCorrect,
    this.submittedByMe = true,
    this.score,
    this.confidence,
    this.reason,
  });

  factory MyAnswer.fromJson(Map<String, dynamic> j) => MyAnswer(
    itemId: j['item_id'] as String? ?? '',
    answer: Answer.fromJson(j['answer']),
    rev: _int(j['rev'], 1),
    submittedAt: _int(j['submitted_at']),
    isCorrect: j['is_correct'] as bool?,
    submittedByMe: j['submitted_by_me'] != false,
    score: _doubleOrNull(j['score']),
    confidence: j['confidence'] as String?,
    reason: j['reason'] as String?,
  );

  final String itemId;
  final Answer answer;
  final int rev;
  final int submittedAt;
  final bool? isCorrect;

  /// Group activities: false when a group mate sent it (S-LIVE-08).
  final bool submittedByMe;

  /// Exam: this answer's score once settled and revealed (S-EXAM-02).
  final double? score;

  /// My own confidence in it: `sure` / `unsure` / `guess` (SDD §22.49).
  final String? confidence;

  /// The one line I gave for it (SDD §22.54.3).
  final String? reason;

  /// This answer marked as the live push marked it (once the key shows).
  MyAnswer marked(bool? correct) => MyAnswer(
    itemId: itemId,
    answer: answer,
    rev: rev,
    submittedAt: submittedAt,
    isCorrect: correct,
    submittedByMe: submittedByMe,
    score: score,
    confidence: confidence,
    reason: reason,
  );
}

/// `GET /activities/{aid}/my-response`: my (or my group's) answers.
class MyResponse {
  const MyResponse({
    this.results = const [],
    this.answerMode = 'individual',
    this.group,
    this.runNo = 1,
    this.submission,
    this.earlyScore,
    this.earlyScoreWaitMs,
    this.review,
  });

  factory MyResponse.fromJson(Map<String, dynamic> j) => MyResponse(
    results: [for (final r in _list(j['results'])) MyAnswer.fromJson(r)],
    answerMode: j['answer_mode'] as String? ?? 'individual',
    group: MyGroup.fromJson(j['group']),
    runNo: _int(j['run_no'], 1),
    submission: j['submission'] is Map ? MySubmission.fromJson(_map(j['submission'])) : null,
    earlyScore: EarlyScore.fromJson(j['early_score']),
    earlyScoreWaitMs: (j['early_score_wait_ms'] as num?)?.toInt(),
    review: j['review'] as String?,
  );

  final List<MyAnswer> results;
  final String answerMode;
  final MyGroup? group;
  final int runNo;

  /// Exam: my paper (S-EXAM-01/02).
  final MySubmission? submission;

  /// Exam: my score so far, before the results are published.
  final EarlyScore? earlyScore;

  /// Set instead of [earlyScore] while answers from the student's other device may still go into the paper: ask again
  /// after this long.
  final int? earlyScoreWaitMs;

  /// Exam: `full` / `paper` / `score`. With `score` [results] is empty once handed in, whatever was handed in.
  final String? review;
}

/// `POST /activities/{aid}/submission` result (T-QST-11).
class SubmissionReceipt {
  const SubmissionReceipt({
    required this.submissionId,
    required this.rev,
    this.acceptedAt = 0,
    this.reviseAllowed = false,
    this.answers = const {},
    this.endsAt,
    this.fromDraft = false,
    this.merged = false,
    this.earlyScore,
  });

  factory SubmissionReceipt.fromJson(Map<String, dynamic> j) => SubmissionReceipt(
    submissionId: j['submission_id'] as String? ?? '',
    rev: _int(j['rev'], 1),
    acceptedAt: _int(j['accepted_at']),
    reviseAllowed: j['revise_allowed'] == true,
    answers: {for (final a in _list(j['answers'])) '${a['item_id']}': _int(a['rev'], 1)},
    endsAt: _intOrNull(j['ends_at']),
    fromDraft: j['from_draft'] == true,
    merged: j['merged'] == true,
    earlyScore: EarlyScore.fromJson(j['early_score']),
  );

  final String submissionId;
  final int rev;
  final int acceptedAt;
  final bool reviseAllowed;

  /// item id → rev.
  final Map<String, int> answers;
  final int? endsAt;

  /// The paper is the server's draft, not what was sent (SDD §22.70).
  final bool fromDraft;

  /// Only what was changed on this device was taken from what was sent, the rest from what the server held.
  final bool merged;

  /// Exam: my score so far, before the results are published.
  final EarlyScore? earlyScore;
}

/// One student row of the review page (named activities only).
class ReviewStudent {
  const ReviewStudent({
    required this.userId,
    required this.displayName,
    this.seatNo,
    this.studentNo,
    this.groupId,
    this.answered = false,
    this.answeredItems = 0,
    this.correctItems,
  });

  factory ReviewStudent.fromJson(Map<String, dynamic> j) => ReviewStudent(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: _intOrNull(j['seat_no']),
    studentNo: j['student_no'] as String?,
    groupId: j['group_id'] as String?,
    answered: j['answered'] == true,
    answeredItems: _int(j['answered_items']),
    correctItems: _intOrNull(j['correct_items']),
  );

  final String userId;
  final String displayName;
  final int? seatNo;
  final String? studentNo;
  final String? groupId;
  final bool answered;
  final int answeredItems;
  final int? correctItems;
}

class ReviewGroup {
  const ReviewGroup({
    required this.id,
    required this.name,
    this.memberIds = const [],
    this.answered = false,
    this.answeredItems = 0,
    this.correctItems,
  });

  factory ReviewGroup.fromJson(Map<String, dynamic> j) => ReviewGroup(
    id: j['group_id'] as String? ?? '',
    name: j['group_name'] as String? ?? '',
    memberIds: j['member_ids'] is List ? (j['member_ids'] as List<dynamic>).cast<String>() : const [],
    answered: j['answered'] == true,
    answeredItems: _int(j['answered_items']),
    correctItems: _intOrNull(j['correct_items']),
  );

  final String id;
  final String name;
  final List<String> memberIds;
  final bool answered;
  final int answeredItems;
  final int? correctItems;
}

/// `GET /activities/{aid}/review` (T-LIVE-11): settled results of one run.
class ActivityReview {
  const ActivityReview({
    required this.activity,
    required this.runNo,
    required this.currentRunNo,
    this.itemCount = 0,
    this.keyedItemCount = 0,
    this.respondentCount = 0,
    this.rosterCount = 0,
    this.groupCount,
    this.stats,
    this.scoreDistribution = const [],
    this.students,
    this.groups,
  });

  factory ActivityReview.fromJson(Map<String, dynamic> j) => ActivityReview(
    activity: Activity.fromJson(_map(j['activity'])),
    runNo: _int(j['run_no'], 1),
    currentRunNo: _int(j['current_run_no'], 1),
    itemCount: _int(j['item_count']),
    keyedItemCount: _int(j['keyed_item_count']),
    respondentCount: _int(j['respondent_count']),
    rosterCount: _int(j['roster_count']),
    groupCount: _intOrNull(j['group_count']),
    stats: j['stats'] is Map ? ActivityStats.fromJson(_map(j['stats'])) : null,
    scoreDistribution: [for (final d in _list(j['score_distribution'])) (correct: _int(d['correct']), count: _int(d['count']))],
    students: j['students'] is List ? [for (final s in _list(j['students'])) ReviewStudent.fromJson(s)] : null,
    groups: j['groups'] is List ? [for (final g in _list(j['groups'])) ReviewGroup.fromJson(g)] : null,
  );

  final Activity activity;
  final int runNo;
  final int currentRunNo;
  final int itemCount;
  final int keyedItemCount;

  /// Students, or groups for a group activity.
  final int respondentCount;
  final int rosterCount;
  final int? groupCount;
  final ActivityStats? stats;
  final List<({int correct, int count})> scoreDistribution;

  /// null for anonymous activities (D-05).
  final List<ReviewStudent>? students;
  final List<ReviewGroup>? groups;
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

// ── M5-F04 scored exams ─────────────────────────────────

/// T-EXAM-13 one draw group: each student gets [pick] of the items whose `draw_group` is [key]; [title] is for staff.
class DrawGroup {
  const DrawGroup({required this.key, this.title, this.pick = 1});

  factory DrawGroup.fromJson(Map<String, dynamic> j) =>
      DrawGroup(key: j['key'] as String? ?? '', title: j['title'] as String?, pick: _int(j['pick'], 1));

  final String key;
  final String? title;
  final int pick;

  DrawGroup copyWith({String? title, int? pick}) => DrawGroup(key: key, title: title ?? this.title, pick: pick ?? this.pick);

  Map<String, Object> toJson() => {'key': key, if (title != null && title!.trim().isNotEmpty) 'title': title!.trim(), 'pick': pick};
}

/// `exam` of an exam activity (T-EXAM-02 random order, T-EXAM-04 / D-06 multi-choice scoring, T-EXAM-11 proctoring,
/// T-EXAM-13 draw groups).
class ExamSettings {
  const ExamSettings({
    this.shuffleItems = false,
    this.shuffleOptions = false,
    this.multiScoring = 'all_or_nothing',
    this.monitor = false,
    this.monitorFullscreen = false,
    this.coverOnBlur = false,
    this.watermark = false,
    this.pageSize,
    this.drawGroups = const [],
    this.review = 'full',
    this.timing = 'class',
    this.latestEndAt,
    this.scoreOnSubmit = false,
  });

  /// What a new exam starts with: the time counts from each student's own start. An exam that says nothing of its
  /// timing (stored before it existed) runs on the class's.
  static const forNewExam = ExamSettings(timing: 'personal');

  factory ExamSettings.fromJson(Map<String, dynamic> j) => ExamSettings(
    shuffleItems: j['shuffle_items'] == true,
    shuffleOptions: j['shuffle_options'] == true,
    multiScoring: j['multi_scoring'] == 'per_option' ? 'per_option' : 'all_or_nothing',
    monitor: j['monitor'] == true,
    monitorFullscreen: j['monitor_fullscreen'] == true,
    coverOnBlur: j['cover_on_blur'] == true,
    watermark: j['watermark'] == true,
    pageSize: switch (j['page_size']) {
      final int n when validPageSize(n) => n,
      _ => null,
    },
    drawGroups: [for (final g in _list(j['draw_groups'])) DrawGroup.fromJson(g)],
    review: switch (j['review']) {
      final String v when v == 'paper' || v == 'score' => v,
      _ => 'full',
    },
    timing: j['timing'] == 'personal' ? 'personal' : 'class',
    latestEndAt: j['latest_end_at'] is int ? j['latest_end_at'] as int : null,
    scoreOnSubmit: j['score_on_submit'] == true,
  );

  final bool shuffleItems;
  final bool shuffleOptions;

  /// `all_or_nothing` / `per_option`.
  final String multiScoring;

  /// T-EXAM-11 proctoring setting (SDD §22.30): proctoring on. Off by default; fixed once the exam is played.
  final bool monitor;

  /// SDD §22.28: with [monitor] on, the Web asks for full screen when the paper starts and records leaving it. Off by
  /// default; fixed like [monitor].
  final bool monitorFullscreen;

  /// With [monitor] on, the questions are hidden while the window is not in use, and the student's number stands faintly
  /// over the paper. A student gets these two and [monitorFullscreen] as they apply to them; staff what is stored, also
  /// with the monitor off. Off by default; fixed like [monitor], but the cover can be lifted while the exam is open.
  final bool coverOnBlur;
  final bool watermark;

  /// SDD §22.93: questions on one page of the student's paper; null = all on one page. The editor also keeps a number
  /// here that is not a [validPageSize] yet, and does not save then.
  final int? pageSize;

  /// Most questions a page can be set to (POLICY.EXAM_PAGE_SIZE_MAX).
  static const pageSizeMax = 50;

  static bool validPageSize(int? n) => n == null || (n >= 1 && n <= pageSizeMax);

  /// T-EXAM-13 per-student question draw (SDD §22.32.2): staff only; [] = everyone gets every item. Fixed once played.
  final List<DrawGroup> drawGroups;

  /// What a student sees after the exam: `full`, `paper` (no key or explanation) or `score` (no question at all). The
  /// server withholds the rest. Fixed once played, like [timing], [latestEndAt] and [scoreOnSubmit].
  final String review;

  /// `personal`: the length counts from each student's own start; `class`: everyone ends together.
  final String timing;
  bool get isPersonal => timing == 'personal';

  /// With [isPersonal], when the exam ends for everyone (epoch ms); null = when the teacher ends it.
  final int? latestEndAt;

  /// A student sees the score marked so far with their hand-in.
  final bool scoreOnSubmit;

  ExamSettings copyWith({
    bool? shuffleItems,
    bool? shuffleOptions,
    String? multiScoring,
    bool? monitor,
    bool? monitorFullscreen,
    bool? coverOnBlur,
    bool? watermark,
    int? Function()? pageSize,
    List<DrawGroup>? drawGroups,
    String? review,
    String? timing,
    int? Function()? latestEndAt,
    bool? scoreOnSubmit,
  }) => ExamSettings(
    shuffleItems: shuffleItems ?? this.shuffleItems,
    shuffleOptions: shuffleOptions ?? this.shuffleOptions,
    multiScoring: multiScoring ?? this.multiScoring,
    monitor: monitor ?? this.monitor,
    monitorFullscreen: monitorFullscreen ?? this.monitorFullscreen,
    coverOnBlur: coverOnBlur ?? this.coverOnBlur,
    watermark: watermark ?? this.watermark,
    pageSize: pageSize == null ? this.pageSize : pageSize(),
    drawGroups: drawGroups ?? this.drawGroups,
    review: review ?? this.review,
    timing: timing ?? this.timing,
    latestEndAt: latestEndAt == null ? this.latestEndAt : latestEndAt(),
    scoreOnSubmit: scoreOnSubmit ?? this.scoreOnSubmit,
  );

  /// The whole object: the API replaces the stored settings, so a missing key would turn it off (or drop the groups).
  Map<String, Object?> toJson() => {
    'shuffle_items': shuffleItems,
    'shuffle_options': shuffleOptions,
    'multi_scoring': multiScoring,
    'monitor': monitor,
    'monitor_fullscreen': monitor && monitorFullscreen,
    'cover_on_blur': coverOnBlur,
    'watermark': watermark,
    'page_size': pageSize,
    'draw_groups': [for (final g in drawGroups) g.toJson()],
    'review': review,
    'timing': timing,
    'latest_end_at': isPersonal ? latestEndAt : null,
    'score_on_submit': scoreOnSubmit,
  };
}

/// Per-student shape of an exam (SDD §22.32.2, as the API's `paperShape`): items each student answers and their
/// full marks — fixed items plus `pick` of each group (a group's items share one point value).
({int itemsPerStudent, double totalPoints}) examPaperShape(List<ActivityItem> items, List<DrawGroup> groups) {
  final fixed = groups.isEmpty
      ? items
      : [
          for (final i in items)
            if (i.drawGroup == null) i,
        ];
  var n = fixed.length;
  var pts = fixed.fold<double>(0, (s, i) => s + (i.points ?? 0));
  for (final g in groups) {
    final inGroup = [
      for (final i in items)
        if (i.drawGroup == g.key) i,
    ];
    final k = g.pick < inGroup.length ? g.pick : inGroup.length;
    n += k;
    pts += k * (inGroup.isEmpty ? 0 : (inGroup.first.points ?? 0));
  }
  return (itemsPerStudent: n, totalPoints: (pts * 100).round() / 100);
}

/// A student's paper (`my_submission` / my-response `submission`; SDD §11.1 submission sub-states).
class MySubmission {
  const MySubmission({
    required this.id,
    this.status = 'in_progress',
    this.startedAt,
    this.submittedAt,
    this.autoScore,
    this.manualScore,
    this.totalScore,
  });

  factory MySubmission.fromJson(Map<String, dynamic> j) => MySubmission(
    id: j['submission_id'] as String? ?? '',
    status: j['status'] as String? ?? 'in_progress',
    startedAt: _intOrNull(j['started_at']),
    submittedAt: _intOrNull(j['submitted_at']),
    autoScore: _doubleOrNull(j['auto_score']),
    manualScore: _doubleOrNull(j['manual_score']),
    totalScore: _doubleOrNull(j['total_score']),
  );

  final String id;

  /// `in_progress` / `submitted` / `graded`.
  final String status;
  final int? startedAt;
  final int? submittedAt;

  /// Only after settle + reveal (S-EXAM-02).
  final double? autoScore;
  final double? manualScore;
  final double? totalScore;

  bool get handedIn => status == 'submitted' || status == 'graded';
}
