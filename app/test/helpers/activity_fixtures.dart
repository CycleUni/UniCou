import 'course_fixtures.dart';
import 'fake_api.dart';

final _now = DateTime.now().millisecondsSinceEpoch;

Map<String, dynamic> optionJson(String id, String label, {bool? correct}) => {'id': id, 'label': label, 'is_correct': ?correct};

/// A single-choice question: A (o1, correct for staff) / B (o2).
Map<String, dynamic> itemJson({
  String type = 'single',
  String prompt = '1+1=?',
  bool withKey = true,
  List<Map<String, dynamic>>? options,
}) => {
  'id': 'i1',
  'type': type,
  'prompt': prompt,
  'max_chars': 1000,
  'options': type == 'text'
      ? <Object>[]
      : (options ?? [optionJson('o1', '2', correct: withKey ? true : null), optionJson('o2', '3', correct: withKey ? false : null)]),
};

Map<String, dynamic> activityJson({
  String id = 'q1',
  String status = 'ready',
  String title = '1+1=?',
  String type = 'single',
  bool anonymous = false,
  bool allowRevise = false,
  bool revealed = false,
  bool showNames = false,
  int? durationSec = 60,
  int? endsAt,
  int rev = 0,
  bool withKey = true,
  String? folderId,
}) => {
  'id': id,
  'course_id': 'c1',
  'folder_id': folderId,
  'kind': 'question',
  'title': title,
  'status': status,
  'anonymous': anonymous,
  'allow_revise': allowRevise,
  'revealed': revealed,
  'show_names': showNames,
  'rev': rev,
  'response_count': null,
  'close_reason': null,
  'duration_sec': durationSec,
  'opened_at': status == 'draft' || status == 'ready' ? null : _now,
  'ends_at': endsAt,
  'closed_at': null,
  'run_no': 1,
  'created_at': _now,
  'items': [itemJson(type: type, withKey: withKey)],
};

/// List row (no items).
Map<String, dynamic> activityRow({String id = 'q1', String status = 'ready', String title = '1+1=?', String type = 'single'}) => {
  'id': id,
  'kind': 'question',
  'title': title,
  'status': status,
  'folder_id': null,
  'item_type': type,
  'anonymous': false,
  'opened_at': null,
  'closed_at': null,
  'run_no': 1,
  'created_at': _now,
  'response_count': null,
  'rev': 0,
};

/// Snapshot / `activity.opened` entry as the DO sends it.
Map<String, dynamic> liveActivity({
  String id = 'q1',
  String phase = 'open',
  String type = 'single',
  bool anonymous = false,
  bool allowRevise = false,
  bool revealed = false,
  bool withKey = false,
  int? endsAt,
  int? answered,
  List<Map<String, Object>>? mine,
  String kind = 'question',
  String answerMode = 'individual',
  Map<String, Object?>? group,
  List<Map<String, dynamic>>? items,
  int runNo = 1,
}) => {
  'activity_id': id,
  'run_no': runNo,
  'kind': kind,
  'answer_mode': answerMode,
  'group': ?group,
  'phase': phase,
  'title': '1+1=?',
  'anonymous': anonymous,
  'allow_revise': allowRevise,
  'revealed': revealed,
  'opened_at': _now,
  'ends_at': endsAt ?? _now + 60000,
  'items': items ?? [itemJson(type: type, withKey: withKey)],
  'answered_count': ?answered,
  'mine': ?mine,
};

Map<String, Object?> statsJson({int o1 = 0, int o2 = 0, int roster = 30, int? correct, List<String>? users, String type = 'single'}) => {
  'answered_count': o1 + o2,
  'roster_count': roster,
  'items': [
    {
      'item_id': 'i1',
      'type': type,
      'answered_count': o1 + o2,
      'option_counts': type == 'text' ? <String, int>{} : {'o1': o1, 'o2': o2},
      'correct_count': correct,
      'answered_user_ids': ?users,
    },
  ],
};

Map<String, dynamic> responseJson(
  String id, {
  String user = 's1',
  String? name = '學生甲',
  List<String>? options,
  String? text,
  bool? correct,
}) => {
  'response_id': id,
  'item_id': 'i1',
  'answer': text != null
      ? {'text': text}
      : {
          'options': options ?? ['o1'],
        },
  'is_correct': correct,
  'submitted_at': DateTime(2026, 11, 22, 10, 0, 5).millisecondsSinceEpoch,
  'rev': 1,
  'user_id': user,
  'display_name': ?name,
};

/// Course c1 as [role], live ticket, and the question bank / activity endpoints.
Routes activityRoutes({
  String role = 'owner',
  List<Map<String, dynamic>> list = const [],
  Map<String, dynamic>? activity,
  Map<String, Object?>? stats,
  List<Map<String, dynamic>> responses = const [],
  bool anonymous = false,
}) => {
  ...courseRoutes(detail: courseDetail(role: role)),
  ...liveTicketRoutes(),
  'GET /courses/c1/activities': (o) async => json({'results': list, 'next_cursor': null}),
  'GET /activities/q1': (o) async => json(activity ?? activityJson()),
  'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'open', 'stats': stats ?? statsJson()}),
  'GET /activities/q1/responses': (o) async =>
      json({'source': 'live', 'phase': 'open', 'anonymous': anonymous, 'results': responses, 'next_cursor': null}),
};

/// Item [id] of a set (`{id}a` / `{id}b` options; the first is the key when [withKey]).
Map<String, dynamic> setItemJson(String id, {String type = 'single', String prompt = '題目', bool withKey = true}) => {
  'id': id,
  'type': type,
  'prompt': prompt,
  'max_chars': 1000,
  'require_image': type == 'image',
  'media_file_id': null,
  'options': type == 'single' || type == 'multi'
      ? [optionJson('${id}a', '甲', correct: withKey ? true : null), optionJson('${id}b', '乙', correct: withKey ? false : null)]
      : <Object>[],
};
