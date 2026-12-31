import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../shared/pdf/pdf_slides.dart';
import '../activities/activity_models.dart';

/// The limits the server enforces (api/src/lib/policy.ts SLIDES_*), checked here first so a teacher hears it early.
const slidesPdfMaxBytes = 20 * 1024 * 1024;
const slidesPagesMax = 50;
const slidesPageMaxBytes = 1024 * 1024;
const slidesDeckMaxBytes = 20 * 1024 * 1024;

class SlideDeckSummary {
  const SlideDeckSummary({required this.id, required this.title, required this.pageCount, required this.bytes, required this.ready});

  factory SlideDeckSummary.fromJson(Map<String, dynamic> j) => SlideDeckSummary(
    id: j['id'] as String,
    title: j['title'] as String,
    pageCount: j['page_count'] as int,
    bytes: j['bytes'] as int,
    ready: j['ready'] == true,
  );

  final String id;
  final String title;
  final int pageCount;
  final int bytes;

  /// False while pages are missing (an upload that did not finish).
  final bool ready;
}

class SlideDeckList {
  const SlideDeckList(this.decks, this.usedBytes, this.quotaBytes);
  final List<SlideDeckSummary> decks;
  final int usedBytes;
  final int quotaBytes;
}

class SlideDeck {
  const SlideDeck({required this.id, required this.title, required this.urls, required this.questions});

  factory SlideDeck.fromJson(Map<String, dynamic> j) {
    final questions = <int, String>{};
    // Oldest first, so the latest question of a page wins.
    for (final q in (j['questions'] as List).cast<Map<String, dynamic>>()) {
      questions[q['page'] as int] = q['activity_id'] as String;
    }
    return SlideDeck(
      id: j['id'] as String,
      title: j['title'] as String,
      urls: [for (final p in (j['pages'] as List).cast<Map<String, dynamic>>()) p['url'] as String],
      questions: questions,
    );
  }

  final String id;
  final String title;

  /// A signed 5-minute URL per page; [urls] `[0]` is page 1.
  final List<String> urls;

  /// Page number → the activity last asked on it.
  final Map<int, String> questions;

  int get pageCount => urls.length;
}

class SlidesRepository {
  SlidesRepository(this._api);
  final ApiClient _api;

  Future<SlideDeckList> list(String courseId) => apiCall(() async {
    final j = (await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/slides')).data!;
    return SlideDeckList(
      [for (final d in (j['results'] as List).cast<Map<String, dynamic>>()) SlideDeckSummary.fromJson(d)],
      j['used_bytes'] as int,
      j['quota_bytes'] as int,
    );
  });

  /// The page a question was asked on, for a student (a signed 5-minute URL); null: none to show.
  Future<String?> questionPage(String activityId) => apiCall(() async {
    final j = (await _api.dio.get<Map<String, dynamic>>('/activities/$activityId/slide')).data!;
    return j['url'] as String?;
  });

  Future<String> create(String courseId, String title, List<SlidePageImage> pages) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$courseId/slides',
      data: {
        'title': title,
        'rights_confirmed': true,
        'pages': [
          for (final p in pages) {'content_type': p.contentType, 'size': p.bytes.length},
        ],
      },
    );
    return res.data!['id'] as String;
  });

  Future<void> putPage(String courseId, String deckId, int page, SlidePageImage image) => apiCall(() async {
    await _api.dio.put<Object?>(
      '/courses/$courseId/slides/$deckId/pages/$page',
      data: image.bytes,
      options: Options(contentType: image.contentType),
    );
  });

  Future<SlideDeck> get(String courseId, String deckId) =>
      apiCall(() async => SlideDeck.fromJson((await _api.dio.get<Map<String, dynamic>>('/courses/$courseId/slides/$deckId')).data!));

  Future<void> delete(String courseId, String deckId) => apiCall(() async {
    await _api.dio.delete<Object?>('/courses/$courseId/slides/$deckId');
  });

  /// Opens a quick question bound to [page].
  Future<Activity> ask(String courseId, String deckId, int page, String type, {required String idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$courseId/slides/$deckId/pages/$page/questions',
      data: {'type': type},
      options: Options(headers: {'Idempotency-Key': idempotencyKey}),
    );
    return Activity.fromJson(res.data!);
  });
}

final slidesRepositoryProvider = Provider<SlidesRepository>((ref) => SlidesRepository(ref.watch(apiClientProvider)));
