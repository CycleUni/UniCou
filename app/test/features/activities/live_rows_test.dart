import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/live_rows.dart';
import 'package:unicou_app/shared/paging/paged.dart' as paged;

Activity row(String id, String s, {String kind = 'question'}) => Activity.fromJson({'id': id, 'kind': kind, 'title': id, 'status': s});

Future<paged.PagedController<Activity>> loaded(List<Activity> rows, {String? next}) async {
  final list = paged.PagedController<Activity>((_) async => paged.Page(rows, next));
  await list.loadMore();
  return list;
}

ActivityChange change(String id, {bool opened = true, String? kind = 'question'}) =>
    ActivityChange(activityId: id, opened: opened, serial: 1, title: 'Q $id', kind: kind);

bool patch(paged.PagedController<Activity> list, ActivityChange c, {bool? history = true, bool exams = false}) =>
    patchLiveRow(list, c, courseId: 'c1', history: history, keeps: (k) => exams ? k == 'exam' : k != 'exam');

void main() {
  test('an opened activity goes in by its time-ordered id, or flips its row to open', () async {
    final list = await loaded([row('03', 'closed'), row('01', 'closed')]);
    expect(patch(list, change('02')), isTrue);
    expect(patch(list, change('03')), isTrue);
    expect([for (final a in list.items) '${a.id}:${a.status}'], ['03:open', '02:open', '01:closed']);
    expect(list.items[1].title, 'Q 02');
  });

  test('an id older than every loaded row waits for its page; a list that holds every page appends it', () async {
    final more = await loaded([row('05', 'closed')], next: 'cursor');
    expect(patch(more, change('04')), isTrue);
    expect(more.items, hasLength(1));
    final all = await loaded([row('05', 'closed')]);
    expect(patch(all, change('04')), isTrue);
    expect([for (final a in all.items) a.id], ['05', '04']);
  });

  test('another tab\'s kind leaves the list alone', () async {
    final list = await loaded([row('01', 'closed')]);
    expect(patch(list, change('02', kind: 'exam')), isTrue);
    expect(list.items, hasLength(1));
  });

  test('settled: closed in place where students keep history, gone where they don\'t; else re-read', () async {
    final kept = await loaded([row('02', 'open'), row('01', 'closed')]);
    expect(patch(kept, change('02', opened: false)), isTrue);
    expect(kept.items.first.status, 'closed');
    final hidden = await loaded([row('02', 'open'), row('01', 'closed')]);
    expect(patch(hidden, change('02', opened: false), history: false), isTrue);
    expect([for (final a in hidden.items) a.id], ['01']);
    // Not known yet, a row the list doesn't hold, or an exam (a make-up window may keep it listed): re-read.
    expect(patch(kept, change('02', opened: false), history: null), isFalse);
    expect(patch(kept, change('09', opened: false)), isFalse);
    final exams = await loaded([row('02', 'open', kind: 'exam')]);
    expect(patch(exams, change('02', opened: false, kind: 'exam'), history: false, exams: true), isFalse);
  });
}
