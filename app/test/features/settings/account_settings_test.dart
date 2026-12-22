import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';

/// `PATCH /me` that echoes the body onto [me] like the backend (notify_prefs merged key by key).
Future<FakeResponse> Function(RequestOptions) patchMe(Map<String, dynamic> me, List<Map<String, dynamic>> sent) => (o) async {
  final body = bodyOf(o);
  sent.add(body);
  final prefs = {
    ...Map<String, dynamic>.from(me['notify_prefs'] as Map? ?? defaultPrefs),
    if (body['notify_prefs'] is Map) ...Map<String, dynamic>.from(body['notify_prefs'] as Map),
  };
  me
    ..addAll(body)
    ..['notify_prefs'] = prefs;
  return json(me);
};

const defaultPrefs = {'announcement': true, 'activity_open': true};

Map<String, dynamic> studentMe({String? studentNo = 'B11001'}) => {
  ...meJson(role: 'student', name: '林同學'),
  'default_student_no': studentNo,
  'notify_prefs': {...defaultPrefs},
};

void main() {
  testWidgets('profile: name and default student number are saved with PATCH /me', (tester) async {
    final me = studentMe();
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({'PATCH /me': patchMe(me, sent)}, me: me);
    final c = await bootApp(tester, api, location: '/me/profile');
    expect(find.text('個人資料'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'B11001'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('profile-name')), '林小明');
    await tester.enterText(find.byKey(const ValueKey('profile-student-no')), 'B11002');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(sent.single, {'display_name': '林小明', 'default_student_no': 'B11002'});
    expect(find.text('已儲存個人資料'), findsOneWidget);
    final state = c.read(authStateProvider) as SignedIn;
    expect(state.displayName, '林小明');
    expect(state.defaultStudentNo, 'B11002');
  });

  testWidgets('profile: an emptied student number is cleared (null); unchanged fields are not sent', (tester) async {
    final me = studentMe();
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({'PATCH /me': patchMe(me, sent)}, me: me);
    final c = await bootApp(tester, api, location: '/me/profile');
    await tester.enterText(find.byKey(const ValueKey('profile-student-no')), '');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(sent.single, {'default_student_no': null});
    expect((c.read(authStateProvider) as SignedIn).defaultStudentNo, isNull);
  });

  testWidgets('profile: global ta accounts have no student number; server field errors show inline', (tester) async {
    final api = await signedInApi({
      'PATCH /me': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'display_name': 'auth.validation.displayNameTooLong'},
        },
      ),
    }, me: meJson(role: 'ta'));
    await bootApp(tester, api, location: '/me/profile');
    expect(find.byKey(const ValueKey('profile-student-no')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('profile-name')), 'x' * 60);
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(find.text('姓名最多 50 個字'), findsOneWidget);
  });

  testWidgets('profile: teachers keep a default student number (they can join courses too)', (tester) async {
    await bootApp(tester, await signedInApi({}), location: '/me/profile');
    expect(find.byKey(const ValueKey('profile-student-no')), findsOneWidget);
  });

  testWidgets('notify prefs: each switch saves only its own key', (tester) async {
    final me = studentMe();
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({'PATCH /me': patchMe(me, sent)}, me: me);
    final c = await bootApp(tester, api, location: '/me/notifications');
    final tile = find.byKey(const ValueKey('notify-activity_open'));
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notify-push-enabled')), findsOneWidget);
    expect(tester.widget<USwitchRow>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(sent.single, {
      'notify_prefs': {'activity_open': false},
    });
    expect(tester.widget<USwitchRow>(tile).value, isFalse);
    final prefs = (c.read(authStateProvider) as SignedIn).notifyPrefs;
    expect([prefs.announcement, prefs.activityOpen], [true, false]);
  });

  testWidgets('notify prefs: only new announcements and questions open; no attendance switch (D-18), old key tolerated', (tester) async {
    final me = studentMe()..['notify_prefs'] = {'announcement': false, 'attendance_open': false, 'activity_open': true};
    final api = await signedInApi({}, me: me);
    final c = await bootApp(tester, api, location: '/me/notifications');
    final tile = find.byKey(const ValueKey('notify-announcement'));
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notify-attendance_open')), findsNothing);
    expect(find.byKey(const ValueKey('notify-activity_open')), findsOneWidget);
    expect(find.text('點名開始'), findsNothing);
    final prefs = (c.read(authStateProvider) as SignedIn).notifyPrefs;
    expect([prefs.announcement, prefs.activityOpen], [false, true]);
  });

  testWidgets('notify prefs: makeup exam starts (exam_makeup) is on by default and saves its own key (T-EXAM-14)', (tester) async {
    final me = studentMe();
    final sent = <Map<String, dynamic>>[];
    final api = await signedInApi({'PATCH /me': patchMe(me, sent)}, me: me);
    final c = await bootApp(tester, api, location: '/me/notifications');
    final tile = find.byKey(const ValueKey('notify-exam_makeup'));
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.widget<USwitchRow>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(sent.single, {
      'notify_prefs': {'exam_makeup': false},
    });
    expect((c.read(authStateProvider) as SignedIn).notifyPrefs.examMakeup, isFalse);
  });

  testWidgets('notify prefs: a failed save puts the switch back and explains', (tester) async {
    final api = await signedInApi({'PATCH /me': (o) async => FakeResponse.error(500, 'common.errInternal')}, me: studentMe());
    await bootApp(tester, api, location: '/me/notifications');
    final tile = find.byKey(const ValueKey('notify-announcement'));
    await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(api.calls('PATCH', '/me'), hasLength(1));
    expect(tester.widget<USwitchRow>(tile).value, isTrue);
    expect(find.text('系統發生錯誤，請稍後再試'), findsOneWidget);
  });

  testWidgets('GET /me without notify_prefs means everything on', (tester) async {
    final api = await signedInApi({});
    final c = await bootApp(tester, api, location: '/me');
    final prefs = (c.read(authStateProvider) as SignedIn).notifyPrefs;
    expect([prefs.announcement, prefs.activityOpen], [true, true]);
  });
}
