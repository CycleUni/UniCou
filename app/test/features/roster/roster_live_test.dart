import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'groups_test.dart' as g show group, staffGroups;
import 'roster_test.dart' show member;

/// Live roster (`course.changed roster` / `groups`, docs/02-SDD.md 9.4.4).
Finder key(String k) => find.byKey(ValueKey(k));

const _hint = {'course_id': 'c1', 'scope': 'roster'};

/// Staff on the roster: [students] is what the server holds (the test changes it), [gate] (when set) holds an answer back.
Future<({FakeApi api, List<Map<String, dynamic>> students})> openRoster(
  WidgetTester tester, {
  int count = 3,
  Completer<void> Function()? gate,
  Size size = const Size(1280, 900),
}) async {
  final students = [for (var i = 1; i <= count; i++) member(i)];
  final api = await signedInApi({
    ...courseRoutes(),
    ...liveTicketRoutes(),
    'GET /courses/c1/members': (o) async {
      if (o.queryParameters['role'] == 'staff') return json({'results': <Object>[], 'next_cursor': null});
      final g = gate?.call();
      if (g != null) await g.future;
      final from = int.tryParse('${o.queryParameters['cursor'] ?? 0}') ?? 0;
      final page = students.skip(from).take(25).toList();
      return json({'results': page, 'next_cursor': from + 25 < students.length ? '${from + 25}' : null});
    },
    'DELETE /courses/c1/members/u1': (o) async => const FakeResponse(204),
  });
  await bootApp(tester, api, location: '/courses/c1/roster', size: size);
  await connectLive(tester, api);
  return (api: api, students: students);
}

int reads(FakeApi api) => api.calls('GET', '/courses/c1/members').where((o) => o.queryParameters['role'] != 'staff').length;

void main() {
  testWidgets('a join: the list is read again in place (rows stay while it loads), the new row appears, one read', (tester) async {
    final gates = <Completer<void>>[];
    var n = 0;
    final r = await openRoster(
      tester,
      gate: () {
        final c = Completer<void>();
        if (++n == 1) {
          c.complete(); // the first read is answered at once; the one a hint causes is held
        } else {
          gates.add(c);
        }
        return c;
      },
    );
    r.students.add(member(4));
    expect(find.text('學生4'), findsNothing);
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pump(const Duration(milliseconds: 100));
    // The read is in flight: nothing blanked, no skeleton.
    expect(find.text('學生1'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    gates.single.complete();
    await tester.pumpAndSettle();
    expect(find.text('學生4'), findsOneWidget);
    expect(reads(r.api), 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('200 hints in a burst are one read at once and one more after the gap', (tester) async {
    final r = await openRoster(tester);
    final start = reads(r.api);
    for (var i = 0; i < 200; i++) {
      r.api.live.last.push('course.changed', data: _hint);
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads(r.api), start + 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(reads(r.api), start + 2);
    await tester.pump(const Duration(seconds: 10));
    expect(reads(r.api), start + 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('scrolled away from the top: no read, no move; a chip offers it; the chip reads and shows the row', (tester) async {
    final r = await openRoster(tester, count: 60);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    final start = reads(r.api);
    r.students.insert(0, member(99));
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(reads(r.api), start);
    expect(key('new-content-chip'), findsOneWidget);
    expect(find.text('名單有更新，點此重新載入'), findsOneWidget);
    await tester.tap(key('new-content-chip'));
    await tester.pumpAndSettle();
    expect(reads(r.api), start + 1);
    expect(key('new-content-chip'), findsNothing);
    expect(find.text('學生99'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a dialog open (removing a member): the update waits, and is applied once the dialog is closed', (tester) async {
    final r = await openRoster(tester);
    final start = reads(r.api);
    await tester.tap(find.descendant(of: key('member-u1'), matching: find.byWidgetPredicate((w) => w is UIconButton && w.tooltip == '退選')));
    await tester.pumpAndSettle();
    r.students.add(member(4));
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(reads(r.api), start); // held: the dialog stays as it is
    expect(find.text('學生4'), findsNothing);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(reads(r.api), start + 1);
    expect(find.text('學生4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('seat-order mode: updates never touch the list being reordered', (tester) async {
    final r = await openRoster(tester);
    await tester.tap(key('roster-more'));
    await tester.pumpAndSettle();
    await tester.tap(key('reorder-seats'));
    await tester.pumpAndSettle();
    final start = reads(r.api);
    r.students.add(member(4));
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(reads(r.api), start);
    expect(key('seat-u4'), findsNothing);
    expect(key('new-content-chip'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a join and a leave are announced to a screen reader (live region)', (tester) async {
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (m) async {
      final data = (m as Map?)?['data'];
      if (data is Map && data['message'] != null) said.add('${data['message']}');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null));
    final r = await openRoster(tester);
    r.students
      ..add(member(4))
      ..add(member(5));
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(said, contains('2 位新成員'));
    await tester.pump(const Duration(seconds: 3));
    r.students.removeAt(0);
    r.api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(said, contains('1 位成員已離開'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another scope or course is ignored', (tester) async {
    final r = await openRoster(tester);
    final start = reads(r.api);
    r.api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'assignments'});
    r.api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'from_the_future'});
    await tester.pumpAndSettle();
    expect(reads(r.api), start);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('groups: a `groups` hint and a `roster` hint read the groups once each; the page stays', (tester) async {
    var calls = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1/members': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      'GET /courses/c1/groups': (o) async {
        calls++;
        return json(
          calls == 1
              ? g.staffGroups()
              : {
                  'groups': [
                    g.group('g1', '第 01 組', [1, 2]),
                    g.group('g2', '第 02 組', [3, 4]),
                  ],
                  'ungrouped': <Object>[],
                },
        );
      },
    });
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(1280, 900));
    await connectLive(tester, api);
    await tester.tap(find.text('分組').last);
    await tester.pumpAndSettle();
    expect(find.text('第 02 組（1 人）'), findsOneWidget);
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'groups'});
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('第 02 組（2 人）'), findsOneWidget);
    api.live.last.push('course.changed', data: _hint);
    await tester.pumpAndSettle();
    expect(calls, 3);
    await tester.pumpWidget(const SizedBox());
  });
}
