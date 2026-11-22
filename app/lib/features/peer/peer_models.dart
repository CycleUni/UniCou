int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const <Object>[])) _map(e)];
List<String> _strings(Object? v) => [for (final e in (v is List ? v : const <Object>[])) '$e'];

/// D-01: each criterion scores 1..max_score, max_score 1..30 (default 10).
const peerScoreMax = 30;
const peerScoreDefault = 10;
const peerCriteriaMax = 20;
const peerCommentMax = 1000;
const peerCriterionNameMax = 50;

/// `inter` = groups rate the presenting group(s); `intra` = members rate their teammates (T-PEER-01/02).
const peerModes = ['inter', 'intra'];

/// One rating criterion (T-PEER-02). [descriptions] index 0 describes score 1.
class PeerCriterion {
  const PeerCriterion({
    this.id,
    required this.name,
    this.maxScore = peerScoreDefault,
    this.descriptions,
    this.ratingEnabled = true,
    this.commentEnabled = true,
  });

  factory PeerCriterion.fromJson(Map<String, dynamic> j) => PeerCriterion(
    id: j['id'] as String?,
    name: j['name'] as String? ?? '',
    maxScore: _int(j['max_score'], peerScoreDefault),
    descriptions: j['descriptions'] is List ? _strings(j['descriptions']) : null,
    ratingEnabled: j['rating_enabled'] != false,
    commentEnabled: j['comment_enabled'] != false,
  );

  final String? id;
  final String name;
  final int maxScore;
  final List<String>? descriptions;
  final bool ratingEnabled;
  final bool commentEnabled;

  /// Label of [score] (1-based), or null when none was written.
  String? describe(int score) {
    final d = descriptions;
    if (d == null || score < 1 || score > d.length) return null;
    final s = d[score - 1].trim();
    return s.isEmpty ? null : s;
  }

  Map<String, Object?> toInput() => {
    'name': name.trim(),
    'max_score': maxScore,
    'descriptions': descriptions == null || descriptions!.every((d) => d.trim().isEmpty) ? null : descriptions,
    'rating_enabled': ratingEnabled,
    'comment_enabled': commentEnabled,
  };
}

class PeerMember {
  const PeerMember({required this.userId, this.displayName = ''});
  final String userId;
  final String displayName;
}

/// The reviewer's snapshotted group (`peer.my_group`): REST carries names, the WS snapshot only ids.
class PeerGroup {
  const PeerGroup({required this.id, this.name = '', this.members = const []});

  static PeerGroup? fromJson(Object? v) {
    if (v is! Map) return null;
    final j = Map<String, dynamic>.from(v);
    return PeerGroup(
      id: j['group_id'] as String? ?? '',
      name: j['group_name'] as String? ?? '',
      members: j['members'] is List
          ? [
              for (final m in _list(j['members']))
                PeerMember(userId: m['user_id'] as String? ?? '', displayName: m['display_name'] as String? ?? ''),
            ]
          : [for (final u in _strings(j['user_ids'])) PeerMember(userId: u)],
    );
  }

  final String id;
  final String name;
  final List<PeerMember> members;
}

/// `peer` of an activity (definition, plus the student's group in REST).
class PeerSettings {
  const PeerSettings({this.mode = 'inter', this.criteria = const [], this.myGroup, this.hasMyGroup = false});

  factory PeerSettings.fromJson(Map<String, dynamic> j) => PeerSettings(
    mode: j['mode'] == 'intra' ? 'intra' : 'inter',
    criteria: [for (final c in _list(j['criteria'])) PeerCriterion.fromJson(c)],
    myGroup: PeerGroup.fromJson(j['my_group']),
    hasMyGroup: j.containsKey('my_group'),
  );

  final String mode;
  final List<PeerCriterion> criteria;
  final PeerGroup? myGroup;
  final bool hasMyGroup;

  bool get isIntra => mode == 'intra';

  Map<String, Object?> toInput() => {
    'mode': mode,
    'criteria': [for (final c in criteria) c.toInput()],
  };
}

/// A group open for rating right now (`peer.targets`).
class PeerTarget {
  const PeerTarget({required this.groupId, this.groupName = '', this.openedAt = 0});

  factory PeerTarget.fromJson(Map<String, dynamic> j) =>
      PeerTarget(groupId: j['group_id'] as String? ?? '', groupName: j['group_name'] as String? ?? '', openedAt: _int(j['opened_at']));

  final String groupId;
  final String groupName;
  final int openedAt;
}

List<PeerTarget> peerTargetsOf(Object? v) => [for (final t in _list(v)) PeerTarget.fromJson(t)];

/// `peer` of a live activity (snapshot / `activity.opened` / `peer.targets` / `peer.reviewed`).
class LivePeer {
  const LivePeer({
    this.mode = 'inter',
    this.criteria = const [],
    this.targets = const [],
    this.myGroup,
    this.hasMyGroup = false,
    this.reviewed = const {},
    this.reviewerCount,
  });

  factory LivePeer.fromJson(Map<String, dynamic> j) => LivePeer(
    mode: j['mode'] == 'intra' ? 'intra' : 'inter',
    criteria: [for (final c in _list(j['criteria'])) PeerCriterion.fromJson(c)],
    targets: peerTargetsOf(j['targets']),
    myGroup: PeerGroup.fromJson(j['my_group']),
    hasMyGroup: j.containsKey('my_group'),
    reviewed: _strings(j['reviewed']).toSet(),
    reviewerCount: j['reviewer_count'] is num ? _int(j['reviewer_count']) : null,
  );

  final String mode;
  final List<PeerCriterion> criteria;
  final List<PeerTarget> targets;
  final PeerGroup? myGroup;
  final bool hasMyGroup;

  /// Target keys I already rated: `g:<group>` / `u:<user>`.
  final Set<String> reviewed;

  /// Staff snapshot only.
  final int? reviewerCount;

  bool get isIntra => mode == 'intra';
}

String peerGroupKey(String groupId) => 'g:$groupId';
String peerUserKey(String userId) => 'u:$userId';

/// One criterion of a review being sent.
class PeerScore {
  const PeerScore({required this.criterionId, this.score, this.comment});
  final String criterionId;
  final int? score;
  final String? comment;

  Map<String, Object?> toJson() => {
    'criterion_id': criterionId,
    'score': score,
    'comment': comment == null || comment!.trim().isEmpty ? null : comment!.trim(),
  };
}

/// `POST /activities/{aid}/peer-reviews` result.
class PeerReviewReceipt {
  const PeerReviewReceipt({this.rev = 1, this.acceptedAt = 0, this.endsAt, this.reviseAllowed = false});

  factory PeerReviewReceipt.fromJson(Map<String, dynamic> j) => PeerReviewReceipt(
    rev: _int(j['rev'], 1),
    acceptedAt: _int(j['accepted_at']),
    endsAt: j['ends_at'] is num ? _int(j['ends_at']) : null,
    reviseAllowed: j['revise_allowed'] == true,
  );

  final int rev;
  final int acceptedAt;
  final int? endsAt;
  final bool reviseAllowed;
}

/// `PUT /activities/{aid}/peer/targets` result.
class PeerTargetsState {
  const PeerTargetsState({this.groupIds = const [], this.targets = const []});

  factory PeerTargetsState.fromJson(Map<String, dynamic> j) =>
      PeerTargetsState(groupIds: _strings(j['group_ids']), targets: peerTargetsOf(j['targets']));

  final List<String> groupIds;
  final List<PeerTarget> targets;
}

class PeerCriterionResult {
  const PeerCriterionResult({required this.criterionId, this.avg, this.count = 0, this.distribution = const []});

  factory PeerCriterionResult.fromJson(Map<String, dynamic> j) => PeerCriterionResult(
    criterionId: j['criterion_id'] as String? ?? '',
    avg: _doubleOrNull(j['avg']),
    count: _int(j['count']),
    distribution: [for (final d in (j['distribution'] is List ? j['distribution'] as List<dynamic> : const [])) _int(d)],
  );

  final String criterionId;
  final double? avg;
  final int count;

  /// distribution[k] = how many gave score k + 1.
  final List<int> distribution;
}

class PeerComment {
  const PeerComment({required this.criterionId, required this.comment, this.submittedAt = 0, this.reviewerName});

  factory PeerComment.fromJson(Map<String, dynamic> j) => PeerComment(
    criterionId: j['criterion_id'] as String? ?? '',
    comment: j['comment'] as String? ?? '',
    submittedAt: _int(j['submitted_at']),
    reviewerName: j['reviewer_name'] as String?,
  );

  final String criterionId;
  final String comment;
  final int submittedAt;

  /// Absent for anonymous activities or with hide_reviewers.
  final String? reviewerName;
}

/// One rated group (inter) or member (intra).
class PeerTargetResult {
  const PeerTargetResult({
    required this.targetType,
    required this.groupId,
    this.groupName = '',
    this.userId,
    this.displayName,
    this.rank,
    this.reviewerCount = 0,
    this.totalAvg,
    this.criteria = const [],
    this.comments = const [],
  });

  factory PeerTargetResult.fromJson(Map<String, dynamic> j) => PeerTargetResult(
    targetType: j['target_type'] as String? ?? 'group',
    groupId: j['group_id'] as String? ?? '',
    groupName: j['group_name'] as String? ?? '',
    userId: j['user_id'] as String?,
    displayName: j['display_name'] as String?,
    rank: j['rank'] is num ? _int(j['rank']) : null,
    reviewerCount: _int(j['reviewer_count']),
    totalAvg: _doubleOrNull(j['total_avg']),
    criteria: [for (final c in _list(j['criteria'])) PeerCriterionResult.fromJson(c)],
    comments: [for (final c in _list(j['comments'])) PeerComment.fromJson(c)],
  );

  final String targetType;
  final String groupId;
  final String groupName;
  final String? userId;
  final String? displayName;
  final int? rank;
  final int reviewerCount;
  final double? totalAvg;
  final List<PeerCriterionResult> criteria;
  final List<PeerComment> comments;

  String get key => targetType == 'user' ? peerUserKey(userId ?? '') : peerGroupKey(groupId);

  PeerCriterionResult? criterion(String? id) {
    for (final c in criteria) {
      if (c.criterionId == id) return c;
    }
    return null;
  }
}

/// `GET /activities/{aid}/peer/results` (T-PEER-04, staff only).
class PeerResults {
  const PeerResults({
    required this.activityId,
    this.runNo = 1,
    this.mode = 'inter',
    this.source = 'none',
    this.phase = 'ready',
    this.anonymous = false,
    this.criteria = const [],
    this.currentTargets = const [],
    this.reviewerCount = 0,
    this.targets = const [],
  });

  factory PeerResults.fromJson(Map<String, dynamic> j) => PeerResults(
    activityId: j['activity_id'] as String? ?? '',
    runNo: _int(j['run_no'], 1),
    mode: j['mode'] == 'intra' ? 'intra' : 'inter',
    source: j['source'] as String? ?? 'none',
    phase: j['phase'] as String? ?? 'ready',
    anonymous: j['anonymous'] == true,
    criteria: [for (final c in _list(j['criteria'])) PeerCriterion.fromJson(c)],
    currentTargets: peerTargetsOf(j['current_targets']),
    reviewerCount: _int(j['reviewer_count']),
    targets: [for (final t in _list(j['targets'])) PeerTargetResult.fromJson(t)],
  );

  final String activityId;
  final int runNo;
  final String mode;
  final String source;
  final String phase;
  final bool anonymous;
  final List<PeerCriterion> criteria;
  final List<PeerTarget> currentTargets;
  final int reviewerCount;
  final List<PeerTargetResult> targets;

  bool get isIntra => mode == 'intra';

  /// Every group of the run's snapshot (from the result rows), in first-seen order.
  List<PeerTarget> get groups {
    final seen = <String, PeerTarget>{};
    for (final t in targets) {
      seen.putIfAbsent(t.groupId, () => PeerTarget(groupId: t.groupId, groupName: t.groupName));
    }
    return seen.values.toList();
  }
}

/// What the peer editor sends (`POST /courses/{cid}/activities` kind `peer`, `PUT /activities/{aid}`).
class PeerDraft {
  const PeerDraft({
    required this.peer,
    this.title,
    this.folderId,
    this.status = 'ready',
    this.anonymous = false,
    this.allowRevise = false,
    this.durationSec,
  });

  final PeerSettings peer;
  final String? title;
  final String? folderId;
  final String status;
  final bool anonymous;
  final bool allowRevise;
  final int? durationSec;

  /// [content] false: title and folder only (played); [withPeer] false: keep the stored criteria
  /// (replaced only while never played).
  Map<String, Object?> toJson({bool content = true, bool withPeer = true}) => {
    if (title != null && title!.trim().isNotEmpty) 'title': title!.trim(),
    'folder_id': folderId,
    if (content) ...{
      'status': status,
      'anonymous': anonymous,
      'allow_revise': allowRevise,
      'duration_sec': durationSec,
      if (withPeer) 'peer': peer.toInput(),
    },
  };
}

/// `12.5` → "12.5", `8.0` → "8", null → "–".
String formatPeerScore(double? v) {
  if (v == null) return '–';
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}
