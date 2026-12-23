import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/changed_reader.dart';
import '../stats/stats_models.dart';
import '../stats/stats_repository.dart' show statsPageLimit;
import 'grade_models.dart';

/// Weighted course grade (T-GRD-08, SDD §22.19).
class GradesRepository {
  GradesRepository(this._api);
  final ApiClient _api;

  Future<GradeScheme> scheme(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/grade-scheme');
    return GradeScheme.fromJson(res.data!);
  });

  /// 409 `common.errConflict` when someone else saved first.
  Future<GradeScheme> saveScheme(String cid, GradeScheme s) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/grade-scheme', data: s.toJson());
    return GradeScheme.fromJson(res.data!);
  });

  /// One page of the staff table; [onComponents] receives the weighted components and the assignment columns.
  Future<StatsFetch<GradeRow>> page(
    String cid, {
    String? cursor,
    void Function(List<GradeComponentInfo>, List<GradeHwColumn>)? onComponents,
  }) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid/grades',
      queryParameters: {'limit': statsPageLimit, 'cursor': ?cursor},
    );
    final d = res.data ?? const <String, dynamic>{};
    onComponents?.call(componentsOf(d), hwColumnsOf(d));
    return StatsReady<GradeRow>([
      for (final r in d['results'] as List<dynamic>? ?? const []) GradeRow.fromJson(Map<String, dynamic>.from(r as Map)),
    ], nextCursor: d['next_cursor'] as String?);
  });

  /// 403 `grades.errHidden` unless the course shows students their grade.
  Future<MyGrade> mine(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/me/grade');
    return MyGrade.fromJson(res.data!);
  });
}

final gradesRepositoryProvider = Provider<GradesRepository>((ref) => GradesRepository(ref.watch(apiClientProvider)));

final gradeSchemeProvider = FutureProvider.autoDispose.family<GradeScheme, String>(
  (ref, cid) => ref.watch(gradesRepositoryProvider).scheme(cid),
  retry: noRetry,
);

/// D28: what the student's grade card shows. "Not released" and "could not be loaded" are different
/// states with different placeholders; neither makes the card disappear.
sealed class MyGradeState {
  const MyGradeState();
}

/// The course shows students their grade.
class MyGradeReady extends MyGradeState {
  const MyGradeReady(this.grade);
  final MyGrade grade;
}

/// The teacher has not released the course grade to students (`grades.errHidden`).
class MyGradeHidden extends MyGradeState {
  const MyGradeHidden();
}

/// The grade could not be read; the card offers a retry.
class MyGradeFailed extends MyGradeState {
  const MyGradeFailed(this.error);
  final Object error;
}

/// Lives as long as [myGradeProvider] is watched and, unlike it, survives its re-reads: that is what keeps the gap between reads.
final _myGradeReaderProvider = Provider.autoDispose.family<ChangedReader, String>((ref, cid) {
  final reader = ChangedReader(() {}, active: () => ref.mounted);
  listenChangedScopeRef(ref, cid, 'grades', reader);
  listenChangedScopeRef(ref, cid, 'assignments', reader);
  return reader;
});

/// The student's grade in the course, as the grade card shows it ([MyGradeState]).
///
/// Kept current by hints (docs/02-SDD.md 9.4.5): scores of an exam shown to me, assignment scores released to me, and a change of
/// the grade scheme; at most one read per [changedReadGap]. The server never pushes a number, the read applies the rules.
final myGradeProvider = FutureProvider.autoDispose.family<MyGradeState, String>((ref, cid) async {
  final reader = ref.watch(_myGradeReaderProvider(cid));
  reader.read = ref.invalidateSelf;
  try {
    return MyGradeReady(await ref.watch(gradesRepositoryProvider).mine(cid));
  } on AppError catch (e) {
    return e.code == 'grades.errHidden' ? const MyGradeHidden() : MyGradeFailed(e);
  } on Object catch (e) {
    return MyGradeFailed(e);
  }
}, retry: noRetry);
