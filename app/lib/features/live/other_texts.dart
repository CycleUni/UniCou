import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';

/// Most pages read for one item (100 answers each): far above any class, a guard against a runaway loop.
const responsePagesMax = 20;

/// Every page of one item's answers (`GET /activities/{aid}/responses?item=`), in the server's order.
Future<List<ResponseEntry>> loadItemResponses(
  ActivitiesRepository repo,
  String activityId,
  String? itemId, {
  String view = 'console',
}) async {
  final out = <ResponseEntry>[];
  String? cursor;
  for (var n = 0; n < responsePagesMax; n++) {
    final page = await repo.responses(activityId, item: itemId, cursor: cursor, view: view);
    out.addAll(page.items);
    cursor = page.nextCursor;
    if (cursor == null) break;
  }
  return out;
}

/// T-QST-13: the "Other" texts of one single-choice item, every page (texts only, never names, D-05).
Future<List<String>> loadOtherTexts(ActivitiesRepository repo, String activityId, String itemId, {String view = 'console'}) async => [
  for (final r in await loadItemResponses(repo, activityId, itemId, view: view))
    if (r.itemId == itemId) ?r.answer.other,
];

/// T-QST-13: the "Other" count of every item in a live `stats` payload, as one comparable key. A student switching
/// to or from "Other" keeps the answer count but moves this, so the texts are fetched again.
String otherCountsKey(Map<String, dynamic>? stats) => [
  for (final i in (stats?['items'] as List<dynamic>? ?? const []))
    if (i is Map && i['other_count'] != null) '${i['item_id']}:${i['other_count']}',
].join(',');
