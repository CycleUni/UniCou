import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

/// Content (1–5, described), expression (1–10), suggestion (comment only).
List<Map<String, Object?>> peerCriteriaJson() => [
  {
    'id': 'c1',
    'name': '內容',
    'max_score': 5,
    'descriptions': ['很差', '待加強', '普通', '良好', '優秀'],
    'rating_enabled': true,
    'comment_enabled': false,
  },
  {'id': 'c2', 'name': '表達', 'max_score': 10, 'descriptions': null, 'rating_enabled': true, 'comment_enabled': true},
  {'id': 'c3', 'name': '建議', 'max_score': 10, 'descriptions': null, 'rating_enabled': false, 'comment_enabled': true},
];

/// Student s1 is in group 1 with student B (s2) and student C (s3).
Map<String, Object?> myPeerGroupJson() => {
  'group_id': 'g1',
  'group_name': '第一組',
  'members': [
    {'user_id': 's1', 'display_name': '學生甲'},
    {'user_id': 's2', 'display_name': '學生乙'},
    {'user_id': 's3', 'display_name': '學生丙'},
  ],
};

/// `GET /activities/p1`.
Map<String, dynamic> peerActivityJson({
  String status = 'ready',
  String mode = 'inter',
  bool anonymous = false,
  bool allowRevise = false,
  int runNo = 1,
  bool student = false,
  int rev = 0,
}) => {
  'id': 'p1',
  'course_id': 'c1',
  'folder_id': null,
  'kind': 'peer',
  'title': '期末報告互評',
  'status': status,
  'answer_mode': 'individual',
  'anonymous': anonymous,
  'allow_revise': allowRevise,
  'revealed': false,
  'show_names': false,
  'rev': rev,
  'response_count': null,
  'duration_sec': null,
  'opened_at': status == 'draft' || status == 'ready' ? null : _now,
  'ends_at': null,
  'closed_at': null,
  'run_no': runNo,
  'created_at': _now,
  'items': <Object>[],
  'peer': {'mode': mode, 'criteria': peerCriteriaJson(), if (student) 'my_group': myPeerGroupJson()},
};

Map<String, Object?> peerTarget(String id, String name) => {'group_id': id, 'group_name': name, 'opened_at': _now};

/// Snapshot entry of a live peer review.
Map<String, dynamic> livePeerJson({
  String phase = 'open',
  String mode = 'inter',
  List<Map<String, Object?>> targets = const [],
  bool student = false,
  List<String> reviewed = const [],
  bool allowRevise = false,
  bool anonymous = false,
  int? reviewerCount,
}) => {
  'activity_id': 'p1',
  'run_no': 1,
  'kind': 'peer',
  'answer_mode': 'individual',
  'phase': phase,
  'title': '期末報告互評',
  'anonymous': anonymous,
  'allow_revise': allowRevise,
  'revealed': false,
  'opened_at': _now,
  'ends_at': null,
  'items': <Object>[],
  'peer': {
    'mode': mode,
    'criteria': peerCriteriaJson(),
    'targets': targets,
    if (student) ...{
      'my_group': {
        'group_id': 'g1',
        'group_name': '第一組',
        'user_ids': ['s1', 's2', 's3'],
      },
      'reviewed': reviewed,
    },
    'reviewer_count': ?reviewerCount,
  },
};

Map<String, Object?> peerTargetResult(
  String groupId,
  String groupName, {
  int? rank,
  double? total,
  int reviewers = 0,
  List<Map<String, Object?>> comments = const [],
}) => {
  'target_type': 'group',
  'group_id': groupId,
  'group_name': groupName,
  'rank': rank,
  'reviewer_count': reviewers,
  'total_avg': total,
  'criteria': [
    {
      'criterion_id': 'c1',
      'avg': total == null ? null : 4.5,
      'count': reviewers,
      'distribution': [0, 0, 0, reviewers ~/ 2, reviewers - reviewers ~/ 2],
    },
    {'criterion_id': 'c2', 'avg': total == null ? null : total - 4.5, 'count': reviewers, 'distribution': List.filled(10, 0)},
    {'criterion_id': 'c3', 'avg': null, 'count': 0, 'distribution': <int>[]},
  ],
  'comments': comments,
};

/// `GET /activities/p1/peer/results`: group 2 first (12.5), group 1 second (10), group 3 unrated.
Map<String, Object?> peerResultsJson({
  String phase = 'open',
  List<Map<String, Object?>> current = const [],
  int reviewers = 4,
  bool withNames = true,
}) => {
  'activity_id': 'p1',
  'run_no': 1,
  'mode': 'inter',
  'source': 'live',
  'phase': phase,
  'anonymous': false,
  'criteria': peerCriteriaJson(),
  'current_targets': current,
  'reviewer_count': reviewers,
  'targets': [
    peerTargetResult(
      'g2',
      '第二組',
      rank: 1,
      total: 12.5,
      reviewers: 4,
      comments: [
        {
          'criterion_id': 'c3',
          'comment': '投影片很清楚',
          'submitted_at': _now,
          if (withNames) ...{'reviewer_id': 's1', 'reviewer_name': '學生甲'},
        },
      ],
    ),
    peerTargetResult('g1', '第一組', rank: 2, total: 10, reviewers: 3),
    peerTargetResult('g3', '第三組'),
  ],
};

/// Staff (owner) routes for the peer review p1 (the console also reads stats / responses).
Routes peerStaffRoutes({Map<String, dynamic>? activity, Map<String, Object?>? results}) => {
  ...activityRoutes(
    list: [
      {...activityRow(id: 'p1', title: '期末報告互評'), 'kind': 'peer', 'item_type': null},
    ],
  ),
  'GET /activities/p1': (o) async => json(activity ?? peerActivityJson(status: 'open')),
  'GET /activities/p1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': null}),
  'GET /activities/p1/responses': (o) async =>
      json({'source': 'live', 'phase': 'open', 'anonymous': false, 'results': <Object>[], 'next_cursor': null}),
  'GET /activities/p1/peer/results': (o) async => json(results ?? peerResultsJson()),
};
