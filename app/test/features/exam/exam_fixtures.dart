import '../../helpers/activity_fixtures.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

/// Exam item [id] with [points]; choice items get `{id}a` (key) / `{id}b`.
Map<String, dynamic> examItem(
  String id, {
  String type = 'single',
  String prompt = '題目',
  double? points = 5,
  bool withKey = true,
  String? explanation,
}) => {...setItemJson(id, type: type, prompt: prompt, withKey: withKey), 'points': points, 'explanation_file_id': explanation};

/// `GET /activities/q1` of an exam (staff copy unless [mySubmission] is given).
Map<String, dynamic> examJson({
  String status = 'open',
  List<Map<String, dynamic>>? items,
  bool revealed = false,
  bool allowRevise = false,
  int? endsAt,
  int runNo = 1,
  Map<String, Object?>? mySubmission,
  bool student = false,
  Map<String, Object?> exam = const {'shuffle_items': true, 'shuffle_options': false, 'multi_scoring': 'all_or_nothing'},
}) {
  final its = items ?? [examItem('i1'), examItem('i2', type: 'text', prompt: '說明理由', points: 5)];
  return {
    // An exam runs 30 minutes by default (D6), not the single-question 60 seconds.
    ...activityJson(
      id: 'q1',
      status: status,
      title: '期中考',
      revealed: revealed,
      allowRevise: allowRevise,
      endsAt: endsAt,
      durationSec: 30 * 60,
    ),
    'kind': 'exam',
    'run_no': runNo,
    'exam': exam,
    'total_points': its.fold<double>(0, (s, i) => s + ((i['points'] as num?)?.toDouble() ?? 0)),
    'items': its,
    if (student) 'order_seed': 12345,
    if (student) 'my_submission': mySubmission,
  };
}

Map<String, Object?> submissionJson({String status = 'in_progress', int? submittedAt, double? auto, double? manual, double? total}) => {
  'submission_id': 'sub1',
  'status': status,
  'started_at': _now - 60000,
  'submitted_at': submittedAt,
  'auto_score': ?auto,
  'manual_score': ?manual,
  'total_score': ?total,
};

/// `GET /activities/{aid}/responses` row of an exam.
Map<String, dynamic> gradeRow(
  String id, {
  String item = 'i2',
  String user = 's1',
  String name = '學生甲',
  String? text = '因為如此',
  List<String>? options,
  double? score,
  int rev = 0,
  bool graded = false,
  int? activeMs,
  int? changes,
}) => {
  'response_id': id,
  'item_id': item,
  'answer': options != null ? {'options': options} : {'text': text},
  'is_correct': options == null ? null : true,
  'submitted_at': _now,
  'rev': 1,
  'user_id': user,
  'display_name': name,
  'score': score,
  'graded_by': graded ? 'u1' : null,
  'graded_at': graded ? _now : null,
  'grade_rev': rev,
  'active_ms': activeMs,
  'changes': changes,
};

/// `GET /activities/q1/exam-stats`: 3 students (s3 never opened the paper), items i1 (choice) / i2 (text).
Map<String, Object?> examStatsJson({List<Map<String, Object?>>? students}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'source': 'd1',
  'total_points': 10,
  'roster_count': 3,
  'submitted_count': 2,
  'graded_count': 1,
  'in_progress_count': 0,
  'not_submitted_count': 1,
  'average': 6.25,
  'median': 6.25,
  'max': 7.5,
  'min': 5,
  'stdev': 1.25,
  'distribution': [
    for (var k = 0; k < 10; k++) {'from': k, 'to': k + 1, 'count': k == 5 || k == 7 ? 1 : 0},
  ],
  'items': [
    {
      'item_id': 'i1',
      'sort': 0,
      'type': 'single',
      'prompt': '1+1=?',
      'points': 5,
      'answered_count': 2,
      'correct_count': 2,
      'correct_rate': 1,
      'graded_count': null,
      'ungraded_count': null,
      'average_score': 5,
      'score_rate': 1,
    },
    {
      'item_id': 'i2',
      'sort': 1,
      'type': 'text',
      'prompt': '說明理由',
      'points': 5,
      'answered_count': 2,
      'correct_count': null,
      'correct_rate': null,
      'graded_count': 1,
      'ungraded_count': 1,
      'average_score': 2.5,
      'score_rate': 0.5,
    },
  ],
  'students':
      students ??
      [
        {
          'user_id': 's1',
          'display_name': '學生甲',
          'seat_no': 1,
          'student_no': 'A001',
          'submission_id': 'sub1',
          'status': 'graded',
          'started_at': 1,
          'submitted_at': 2,
          'auto_score': 5,
          'manual_score': 2.5,
          'total_score': 7.5,
        },
        {
          'user_id': 's2',
          'display_name': '學生乙',
          'seat_no': 2,
          'student_no': 'A002',
          'submission_id': 'sub2',
          'status': 'submitted',
          'started_at': 1,
          'submitted_at': 2,
          'auto_score': 5,
          'manual_score': null,
          'total_score': 5,
        },
        {
          'user_id': 's3',
          'display_name': '學生丙',
          'seat_no': 3,
          'student_no': 'A003',
          'submission_id': null,
          'status': null,
          'started_at': null,
          'submitted_at': null,
          'auto_score': null,
          'manual_score': null,
          'total_score': null,
        },
      ],
};
