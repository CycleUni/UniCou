import '../live_socket.dart' show LiveEnvelope;
import 'codec.dart';

/// One question on the anonymous Q&A wall (T-INT-05/06, S-INT-03/04; SDD §22.21). Never the author:
/// a student only learns which questions are [mine] and which they [voted] for.
class QaQuestion {
  const QaQuestion({
    required this.id,
    required this.text,
    this.createdAt = 0,
    this.votes = 0,
    this.answered = false,
    this.pinned = false,
    this.hidden = false,
    this.mine = false,
    this.voted = false,
  });

  factory QaQuestion.fromJson(Map<String, dynamic> j) => QaQuestion(
    id: j['id'] as String,
    text: j['text'] as String? ?? '',
    createdAt: liveInt(j['created_at']),
    votes: liveInt(j['votes']),
    answered: j['answered'] == true,
    pinned: j['pinned'] == true,
    hidden: j['hidden'] == true,
    mine: j['mine'] == true,
    voted: j['voted'] == true,
  );

  final String id;
  final String text;
  final int createdAt;
  final int votes;
  final bool answered;
  final bool pinned;

  /// Staff only: hidden from students.
  final bool hidden;
  final bool mine;
  final bool voted;

  QaQuestion copyWith({int? votes, bool? answered, bool? pinned, bool? hidden, bool? mine, bool? voted}) => QaQuestion(
    id: id,
    text: text,
    createdAt: createdAt,
    votes: votes ?? this.votes,
    answered: answered ?? this.answered,
    pinned: pinned ?? this.pinned,
    hidden: hidden ?? this.hidden,
    mine: mine ?? this.mine,
    voted: voted ?? this.voted,
  );

  /// A pushed copy of this question: the server's fields, this viewer's own flags kept (pushes carry none).
  QaQuestion mergedFrom(QaQuestion pushed) =>
      pushed.copyWith(mine: mine || pushed.mine, voted: voted || pushed.voted, hidden: pushed.hidden);
}

/// How the wall is listed: most upvoted (pinned first) or newest first.
enum QaSort { top, newest }

/// The anonymous Q&A wall (SDD §22.21): on / off and its questions.
class LiveQa {
  const LiveQa({this.open = false, this.openedAt, this.questions = const {}});

  factory LiveQa.fromJson(Map<String, dynamic> j) => LiveQa(
    open: j['open'] == true,
    openedAt: liveIntOrNull(j['opened_at']),
    questions: {
      for (final q in (j['questions'] as List<dynamic>? ?? const []))
        if (q is Map) (q['id'] as String): QaQuestion.fromJson(liveMap(q)),
    },
  );

  final bool open;
  final int? openedAt;
  final Map<String, QaQuestion> questions;

  /// Pinned first, then by [sort]; ties oldest first.
  List<QaQuestion> sorted(QaSort sort) => questions.values.toList()
    ..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final byTime = a.createdAt.compareTo(b.createdAt);
      if (sort == QaSort.newest) return byTime != 0 ? -byTime : a.id.compareTo(b.id);
      if (a.votes != b.votes) return b.votes.compareTo(a.votes);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });

  LiveQa withQuestions(Map<String, QaQuestion> q) => LiveQa(open: open, openedAt: openedAt, questions: q);

  /// Optimistic switch / clear flip (the response / push then confirms it; a failure restores the old copy).
  LiveQa copyWith({bool? open, int? openedAt, Map<String, QaQuestion>? questions}) =>
      LiveQa(open: open ?? this.open, openedAt: openedAt ?? this.openedAt, questions: questions ?? this.questions);

  /// [q] in, merged with what this viewer already knew about it.
  LiveQa upsert(QaQuestion q) {
    final cur = questions[q.id];
    return withQuestions({...questions, q.id: cur == null ? q : cur.mergedFrom(q)});
  }

  LiveQa without(String id) => withQuestions({...questions}..remove(id));
}

/// Folds the Q&A wall's events (SDD §22.21) into [qa]; any other event returns [qa] itself.
/// `cleared`: the list went with it.
LiveQa reduceQa(LiveQa qa, LiveEnvelope e) {
  final d = e.data;
  switch (e.type) {
    case 'snapshot':
      return d['qa'] is Map ? LiveQa.fromJson(liveMap(d['qa'])) : const LiveQa();
    case 'qa.state':
      return LiveQa(
        open: d['open'] == true,
        openedAt: liveIntOrNull(d['opened_at']),
        questions: d['cleared'] == true ? const {} : qa.questions,
      );
    case 'qa.question' when d['id'] is String:
      return qa.upsert(QaQuestion.fromJson(d));
    case 'qa.removed' when d['id'] is String:
      return qa.without(d['id'] as String);
    case 'qa.mine' when d['id'] is String:
      final q = qa.questions[d['id']];
      return q == null ? qa : qa.withQuestions({...qa.questions, q.id: q.copyWith(mine: true)});
    case 'qa.voted' when d['id'] is String:
      final q = qa.questions[d['id']];
      return q == null ? qa : qa.withQuestions({...qa.questions, q.id: q.copyWith(voted: d['voted'] == true)});
    case 'qa.votes':
      final next = {...qa.questions};
      for (final v in (d['votes'] as List<dynamic>? ?? const [])) {
        if (v is! Map) continue;
        final q = next[v['id']];
        if (q != null) next[q.id] = q.copyWith(votes: liveInt(v['votes'], q.votes));
      }
      return qa.withQuestions(next);
    default:
      return qa;
  }
}
