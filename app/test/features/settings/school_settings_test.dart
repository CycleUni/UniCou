import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/theme/app_icons.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const _a = {'id': 'sch-a', 'name': '甲大學'};
const _b = {'id': 'sch-b', 'name': '乙科大'};

Map<String, dynamic> _me({Map<String, dynamic>? school}) => {...meJson(role: 'student', name: '林同學'), 'school': school};

/// `PATCH /me` for school_id: echoes the picked school like the backend.
Future<FakeResponse> Function(RequestOptions) _patch(Map<String, dynamic> me, List<Map<String, dynamic>> sent) => (o) async {
  final body = bodyOf(o);
  sent.add(body);
  if (body.containsKey('school_id')) {
    final id = body['school_id'];
    me['school'] = id == null ? null : [_a, _b].firstWhere((s) => s['id'] == id);
  }
  return json(me);
};

Future<void> _openPicker(WidgetTester tester) async {
  final tile = find.byKey(const ValueKey('school-tile'));
  await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('school: none by default; picking one sends school_id and shows it', (tester) async {
    final me = _me();
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      'GET /schools': (o) async => json({
        'results': [_a, _b],
      }),
      'PATCH /me': _patch(me, sent),
    }, me: me);
    final c = await bootApp(tester, api, location: '/me/school');
    expect(find.text('未選擇'), findsOneWidget);
    await _openPicker(tester);
    expect(find.text('甲大學'), findsOneWidget);
    expect(find.text('乙科大'), findsOneWidget);
    expect(find.byKey(const ValueKey('school-search')), findsNothing); // short list: no search box
    await tester.tap(find.byKey(const ValueKey('school-option-sch-b')));
    await tester.pumpAndSettle();
    expect(sent.single, {'school_id': 'sch-b'});
    expect(find.text('已更新學校'), findsOneWidget);
    expect((c.read(authStateProvider) as SignedIn).school, const SchoolRef(id: 'sch-b', name: '乙科大'));
    expect(find.text('未選擇'), findsNothing);
  });

  testWidgets('school: choosing "no selection" clears it (null); picking the current school or dismissing sends nothing', (tester) async {
    final me = _me(school: _a);
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({
      'GET /schools': (o) async => json({
        'results': [_a, _b],
      }),
      'PATCH /me': _patch(me, sent),
    }, me: me);
    final c = await bootApp(tester, api, location: '/me/school');
    expect(find.text('甲大學'), findsOneWidget);

    await _openPicker(tester);
    await tester.tap(find.byKey(const ValueKey('school-option-sch-a')));
    await tester.pumpAndSettle();
    await _openPicker(tester);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);

    await _openPicker(tester);
    await tester.tap(find.byKey(const ValueKey('school-option-none')));
    await tester.pumpAndSettle();
    expect(sent.single, {'school_id': null});
    expect((c.read(authStateProvider) as SignedIn).school, isNull);
  });

  testWidgets('school: one the account does not choose is shown without a way to change it', (tester) async {
    final api = await signedInApi(
      {},
      me: {
        ..._me(school: _a),
        'school_managed': true,
      },
    );
    await bootApp(tester, api, location: '/me/school');
    expect(find.text('甲大學'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('school-tile')), matching: find.byIcon(AppIcons.chevronRight)), findsNothing);
    await _openPicker(tester);
    expect(find.byKey(const ValueKey('school-option-none')), findsNothing);
    expect(find.textContaining('此欄位為選填'), findsNothing);
  });

  testWidgets('school: a refused move (courses would not fit) shows the reason inline and keeps the old school', (tester) async {
    final me = _me(school: _a);
    final api = await signedInApi({
      'GET /schools': (o) async => json({
        'results': [_a, _b],
      }),
      'PATCH /me': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'school_id': 'courses.validation.periodsMeetingOutOfRange'},
          'course_count': 2,
        },
      ),
    }, me: me);
    final c = await bootApp(tester, api, location: '/me/school');
    await _openPicker(tester);
    await tester.tap(find.byKey(const ValueKey('school-option-sch-b')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('school-error')), findsOneWidget);
    expect((c.read(authStateProvider) as SignedIn).school?.id, 'sch-a');
  });

  testWidgets('school: a long list gets a search box; a failed list load can be retried', (tester) async {
    final many = [
      for (var i = 0; i < 10; i++) {'id': 's$i', 'name': i == 7 ? '特別學院' : '學校$i'},
    ];
    var fail = true;
    final api = await signedInApi({
      'GET /schools': (o) async => fail ? FakeResponse.error(503, 'common.errUnavailable') : json({'results': many}),
    }, me: _me());
    await bootApp(tester, api, location: '/me/school');
    await _openPicker(tester);
    expect(find.text('重試'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('school-search')), '特別');
    await tester.pumpAndSettle();
    expect(find.text('特別學院'), findsOneWidget);
    expect(find.text('學校3'), findsNothing);
  });

  testWidgets('personal periods: "from my school" asks for the user\'s own school table', (tester) async {
    final queries = <Map<String, dynamic>>[];
    final api = await signedInApi({
      'GET /periods': (o) async {
        queries.add(Map<String, dynamic>.from(o.queryParameters));
        return json(periodTable(source: 'school'));
      },
    }, me: _me(school: _b));
    await bootApp(tester, api, location: '/me/periods', size: const Size(800, 1600));
    final edit = find.byKey(const ValueKey('my-periods-edit'));
    await tester.scrollUntilVisible(edit, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('period-template-school')));
    await tester.pumpAndSettle();
    expect(queries.single, {'school_id': 'sch-b'});
  });
}
