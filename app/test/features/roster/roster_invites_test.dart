import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/date_text.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

int inDays(int days) => DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch;

String shown(WidgetTester tester, int ms) =>
    dateText(AppLocalizations.of(tester.element(find.byKey(const ValueKey('roster-search')))), DateTime.fromMillisecondsSinceEpoch(ms));

Map<String, dynamic> row(
  String id, {
  String? name,
  bool activated = true,
  String joinedVia = 'import',
  String role = 'student',
  int? expires,
  List<Object> duplicates = const [],
  Map<String, Object>? mergeRefused,
}) => {
  'user_id': id,
  'display_name': name ?? '學生$id',
  'email': '$id@school.edu.tw',
  'student_no': 'B$id',
  'seat_no': 1,
  'course_role': role,
  'joined_via': joinedVia,
  'activated': activated,
  'invite_expires_at': expires,
  'duplicates': duplicates,
  'merge_refused': mergeRefused,
};

Map<String, Object> twin(String id, {required bool activated, String reason = 'student_no'}) => {
  'user_id': id,
  'display_name': '學生$id',
  'email': '$id@school.edu.tw',
  'activated': activated,
  'reason': reason,
};

Routes routes(List<Map<String, dynamic>> students, {List<Map<String, dynamic>> staff = const [], int soon = 0, bool archived = false}) => {
  ...courseRoutes(detail: {...courseDetail(), if (archived) 'archived_at': 1}),
  'GET /courses/c1/members': (o) async {
    final rows = o.queryParameters['role'] == 'staff' ? staff : students;
    return json({
      'results': rows,
      'next_cursor': null,
      'invites': {
        'pending': [...students, ...staff].where((r) => r['activated'] == false).length,
        'expiring_soon': soon,
        'earliest_expires_at': null,
        'warning_days': 14,
      },
    });
  },
};

Map<String, dynamic> renewal({int renewed = 1, int activated = 0, int notRenewed = 0, int? expires}) => {
  'renewed': renewed,
  'activated': activated,
  'not_renewed': notRenewed,
  'invite_expires_at': expires,
};

const centerConfig = AppConfig(webAuthMode: 'cookie', accountCenterUrl: 'https://account.example.com/');

Future<void> openMenu(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a pending invitation shows its end date; one about to expire says so in words', (tester) async {
    final later = inDays(60);
    final soon = inDays(5);
    final api = await signedInApi(
      routes([row('1', activated: false, expires: later), row('2', activated: false, expires: soon), row('3')], soon: 1),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.text('邀請效期至 ${shown(tester, later)}'), findsOneWidget);
    expect(find.text('即將到期：邀請只到 ${shown(tester, soon)}'), findsOneWidget);
    expect(find.byKey(const ValueKey('invite-expiry-3')), findsNothing);
    expect(find.byKey(const ValueKey('invites-expiring')), findsOneWidget);
    // Claimed members keep the plain remove button.
    expect(find.byKey(const ValueKey('member-menu-3')), findsNothing);
  });

  testWidgets('renewing one invitation posts to that member and reports the new date', (tester) async {
    final until = inDays(90);
    final api = await signedInApi({
      ...routes([row('1', activated: false, expires: inDays(5))]),
      'POST /courses/c1/members/1/invite/renew': (o) async => json(renewal(expires: until)),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.byKey(const ValueKey('invites-expiring')), findsNothing);
    await openMenu(tester, 'member-menu-1');
    await tester.tap(find.byKey(const ValueKey('renew-invite')));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/courses/c1/members/1/invite/renew'), hasLength(1));
    expect(find.text('已續期 1 份邀請，效期至 ${shown(tester, until)}。'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/members'), hasLength(2));
  });

  testWidgets('"renew all" sits under more and reports what could not be renewed', (tester) async {
    final until = inDays(90);
    final api = await signedInApi({
      ...routes([row('1', activated: false, expires: inDays(5))]),
      'POST /courses/c1/invites/renew': (o) async => json(renewal(renewed: 2, activated: 1, notRenewed: 3, expires: until)),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.byKey(const ValueKey('renew-all')), findsNothing);
    await openMenu(tester, 'roster-more');
    await tester.tap(find.byKey(const ValueKey('renew-all')));
    await tester.pumpAndSettle();
    expect(find.text('已續期 2 份邀請，效期至 ${shown(tester, until)}。\n1 人已經登入啟用，不需要續期。\n3 份無法續期：帳號服務找不到。到期移除後請重新匯入。'), findsOneWidget);
  });

  testWidgets('claimed meanwhile: the error is shown and the list is read again', (tester) async {
    final api = await signedInApi({
      ...routes([row('1', activated: false, expires: inDays(40))]),
      'POST /courses/c1/members/1/invite/renew': (o) async => FakeResponse.error(409, 'roster.errInviteNotPending'),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    await openMenu(tester, 'member-menu-1');
    await tester.tap(find.byKey(const ValueKey('renew-invite')));
    await tester.pumpAndSettle();
    expect(find.text('此成員沒有待認領的邀請，不需要續期'), findsOneWidget);
    expect(api.calls('GET', '/courses/c1/members'), hasLength(2));
  });

  testWidgets('a pending TA can be renewed from the staff list but not removed', (tester) async {
    final api = await signedInApi(
      routes(
        [],
        staff: [row('t', role: 'ta', activated: false, expires: inDays(40))],
      ),
    );
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.text('教師與助教'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'member-menu-t');
    expect(find.byKey(const ValueKey('renew-invite')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-member')), findsNothing);
  });

  testWidgets('an archived course offers no renewal', (tester) async {
    final api = await signedInApi(routes([row('1', activated: false, expires: inDays(5))], soon: 1, archived: true));
    await bootApp(tester, api, location: '/courses/c1/roster');
    expect(find.byKey(const ValueKey('invites-expiring')), findsNothing);
    expect(find.byKey(const ValueKey('member-menu-1')), findsNothing);
    await openMenu(tester, 'roster-more');
    expect(find.byKey(const ValueKey('renew-all')), findsNothing);
  });

  testWidgets('self-joined twin of an unclaimed invitation: explained, and removable after confirming', (tester) async {
    final api = await signedInApi({
      ...routes([
        row('self', joinedVia: 'join_code', duplicates: [twin('school', activated: false)]),
        row('school', activated: false, expires: inDays(40), duplicates: [twin('self', activated: true)]),
      ]),
      'DELETE /courses/c1/members/self': (o) async => const FakeResponse(204),
    });
    await bootApp(tester, api, location: '/courses/c1/roster');
    await tester.tap(find.byKey(const ValueKey('duplicate-self')));
    await tester.pumpAndSettle();
    expect(find.textContaining('請學生改用 school@school.edu.tw 登入認領'), findsOneWidget);
    expect(find.textContaining('學號相同'), findsOneWidget);
    // No account center configured: no entry to it.
    expect(find.byKey(const ValueKey('copy-account-center')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('duplicate-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(api.calls('DELETE', '/courses/c1/members/self'), hasLength(1));
  });

  testWidgets('two signed-in accounts: says they cannot be merged and offers no removal; account center link when set', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final api = await signedInApi(
      routes([
        row(
          '1',
          joinedVia: 'join_code',
          duplicates: [twin('2', activated: true, reason: 'name')],
        ),
      ]),
    );
    await bootApp(tester, api, location: '/courses/c1/roster', config: centerConfig);
    await tester.tap(find.byKey(const ValueKey('duplicate-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('請學生本人合併兩個帳號'), findsOneWidget);
    expect(find.textContaining('以學校信箱帳號的為準'), findsOneWidget);
    expect(find.textContaining('也可能只是同名的兩個人'), findsOneWidget);
    expect(find.byKey(const ValueKey('duplicate-remove')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('copy-account-center')));
    await tester.tap(find.byKey(const ValueKey('copy-account-center')));
    await tester.pumpAndSettle();
    expect(copied, 'https://account.example.com/');
  });

  testWidgets('a refused merge is explained in plain words', (tester) async {
    final api = await signedInApi(
      routes([
        row('1', mergeRefused: {'reason': 'auth.errMergeSharedCourse', 'at': 0}),
        row('2', mergeRefused: {'reason': 'auth.errMergeBusy', 'at': 0}),
        row('3', mergeRefused: {'reason': 'auth.errSomethingNew', 'at': 0}),
        row('4', mergeRefused: {'reason': 'auth.errMergeRoleConflict', 'at': 0}),
        row('5', mergeRefused: {'reason': 'auth.errMergeSuspended', 'at': 0}),
      ]),
    );
    await bootApp(tester, api, location: '/courses/c1/roster', size: const Size(390, 1500));
    expect(find.textContaining('現在可以了'), findsOneWidget);
    expect(find.textContaining('一個帳號是教師或助教'), findsOneWidget);
    expect(find.textContaining('結束後再試一次'), findsOneWidget);
    expect(find.textContaining('系統沒有接受這次合併'), findsOneWidget);
    // Course staff are not told that an account is banned.
    expect(find.textContaining('請學生聯絡 UniCou 管理員'), findsOneWidget);
    expect(find.textContaining('停權'), findsNothing);
  });

  for (final size in [const Size(320, 640), const Size(1280, 900)]) {
    testWidgets('${size.width.toInt()} px at 200% text: rows, notice and duplicate dialog fit', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await signedInApi(
        routes([
          row(
            'self',
            name: '歐陽非常長的姓名同學',
            joinedVia: 'join_code',
            duplicates: [twin('school', activated: false)],
            mergeRefused: {'reason': 'auth.errMergeBusy', 'at': 0},
          ),
          row('school', activated: false, expires: inDays(5), duplicates: [twin('self', activated: true)]),
        ], soon: 1),
      );
      await bootApp(tester, api, location: '/courses/c1/roster', size: size, config: centerConfig);
      expect(tester.takeException(), isNull);
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.byKey(const ValueKey('duplicate-self')), 100, scrollable: list);
      await tester.ensureVisible(find.byKey(const ValueKey('duplicate-self')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('duplicate-self')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('duplicates-dialog')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
