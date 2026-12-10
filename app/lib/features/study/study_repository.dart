import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
List<String> _strings(Object? v) => [
  if (v is List)
    for (final e in v) '$e',
];

class ReviewOption {
  const ReviewOption({required this.id, required this.label, this.mediaFileId, this.correct = false});

  factory ReviewOption.fromJson(Map<String, dynamic> j) => ReviewOption(
    id: j['id'] as String? ?? '',
    label: j['label'] as String? ?? '',
    mediaFileId: j['media_file_id'] as String?,
    correct: j['is_correct'] == true,
  );

  final String id;
  final String label;
  final String? mediaFileId;

  /// Only the review book carries the key.
  final bool correct;
}

/// One question of the review queue or the review book (SDD §22.52).
class ReviewQuestion {
  const ReviewQuestion({
    required this.itemId,
    required this.activityTitle,
    required this.courseTitle,
    required this.multi,
    required this.prompt,
    required this.options,
    required this.reason,
    this.mediaFileId,
    this.dueAt,
    this.mine = const [],
  });

  factory ReviewQuestion.fromJson(Map<String, dynamic> j) => ReviewQuestion(
    itemId: j['item_id'] as String? ?? '',
    activityTitle: j['activity_title'] as String? ?? '',
    courseTitle: j['course_title'] as String? ?? '',
    multi: j['type'] == 'multi',
    prompt: j['prompt'] as String? ?? '',
    mediaFileId: j['media_file_id'] as String?,
    reason: j['reason'] as String? ?? '',
    dueAt: (j['due_at'] as num?)?.toInt(),
    mine: _strings(j['my_option_ids']),
    options: [for (final o in _list(j['options'])) ReviewOption.fromJson(o)],
  );

  final String itemId;
  final String activityTitle;
  final String courseTitle;
  final bool multi;
  final String prompt;
  final String? mediaFileId;

  /// `sure_wrong` / `wrong` / `unsure_correct`.
  final String reason;

  /// Null: learned.
  final int? dueAt;

  /// The options picked in class (review book only).
  final List<String> mine;
  final List<ReviewOption> options;
}

/// `GET /me/review/queue`.
class ReviewQueue {
  const ReviewQueue({this.due = 0, this.scheduled = 0, this.learned = 0, this.nextDueAt, this.items = const []});

  factory ReviewQueue.fromJson(Map<String, dynamic> j) => ReviewQueue(
    due: _int(j['due_count']),
    scheduled: _int(j['scheduled_count']),
    learned: _int(j['learned_count']),
    nextDueAt: (j['next_due_at'] as num?)?.toInt(),
    items: [for (final i in _list(j['items'])) ReviewQuestion.fromJson(i)],
  );

  final int due;
  final int scheduled;
  final int learned;
  final int? nextDueAt;
  final List<ReviewQuestion> items;

  bool get isEmpty => due == 0 && scheduled == 0 && learned == 0;
}

class ReviewFeedback {
  const ReviewFeedback({required this.correct, required this.key, this.dueAt});

  factory ReviewFeedback.fromJson(Map<String, dynamic> j) =>
      ReviewFeedback(correct: j['correct'] == true, key: _strings(j['correct_option_ids']), dueAt: (j['due_at'] as num?)?.toInt());

  final bool correct;
  final List<String> key;

  /// Null: learned, not asked again.
  final int? dueAt;
}

class StudyReminder {
  const StudyReminder({this.enabled = false, this.hour = 19});

  factory StudyReminder.fromJson(Map<String, dynamic> j) =>
      StudyReminder(enabled: j['enabled'] == true, hour: (j['hour'] as num?)?.toInt() ?? 19);

  final bool enabled;

  /// Taiwan time.
  final int hour;
}

class Hotspot {
  const Hotspot({required this.title, required this.prompt, required this.answered, required this.wrong, required this.misconceptions});

  factory Hotspot.fromJson(Map<String, dynamic> j) => Hotspot(
    title: j['activity_title'] as String? ?? '',
    prompt: j['prompt'] as String? ?? '',
    answered: _int(j['answered']),
    wrong: _int(j['wrong']),
    misconceptions: [for (final m in _list(j['misconceptions'])) '${_map(m)['label']}'],
  );

  final String title;
  final String prompt;
  final int answered;
  final int wrong;
  final List<String> misconceptions;

  int get percentWrong => answered == 0 ? 0 : (wrong * 100 / answered).round();
}

/// Spaced review and the study reminder (SDD §22.52).
class StudyRepository {
  StudyRepository(this._api);
  final ApiClient _api;

  Future<Map<String, dynamic>> _get(String path) => apiCall(() async => _map((await _api.dio.get<Map<String, dynamic>>(path)).data));

  Future<ReviewQueue> queue() async => ReviewQueue.fromJson(await _get('/me/review/queue'));

  Future<List<ReviewQuestion>> book() async => [
    for (final i in _list((await _get('/me/review/book'))['items'])) ReviewQuestion.fromJson(i),
  ];

  Future<ReviewFeedback> answer(String itemId, List<String> options) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/me/review/items/$itemId', data: {'options': options});
    return ReviewFeedback.fromJson(res.data!);
  });

  Future<StudyReminder> reminder() async => StudyReminder.fromJson(await _get('/me/study-reminder'));

  Future<StudyReminder> setReminder({bool? enabled, int? hour}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/me/study-reminder', data: {'enabled': ?enabled, 'hour': ?hour});
    return StudyReminder.fromJson(res.data!);
  });

  Future<List<Hotspot>> hotspots(String cid) async => [
    for (final i in _list((await _get('/courses/$cid/review-hotspots'))['items'])) Hotspot.fromJson(i),
  ];
}

final studyRepositoryProvider = Provider<StudyRepository>((ref) => StudyRepository(ref.watch(apiClientProvider)));

String? _userOf(Ref ref) => ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));

final reviewQueueProvider = FutureProvider.autoDispose<ReviewQueue>((ref) {
  _userOf(ref);
  return ref.watch(studyRepositoryProvider).queue();
}, retry: (_, _) => null);

final reviewBookProvider = FutureProvider.autoDispose<List<ReviewQuestion>>((ref) {
  _userOf(ref);
  return ref.watch(studyRepositoryProvider).book();
}, retry: (_, _) => null);

final studyReminderProvider = FutureProvider.autoDispose<StudyReminder>((ref) {
  _userOf(ref);
  return ref.watch(studyRepositoryProvider).reminder();
}, retry: (_, _) => null);
