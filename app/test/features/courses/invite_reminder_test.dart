import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/features/courses/course_badges.dart';
import 'package:unicou_app/shared/ui/ui.dart' show UBadge;

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

Routes routes({int? expiring = 3, bool archived = false}) => {
  ...courseRoutes(detail: {...courseDetail(), if (archived) 'archived_at': 1}),
  'GET /courses/c1/badges': (o) async => json({'announcements': 0, 'assignments': null, 'discussions': 0, 'invites_expiring': expiring}),
};

Finder rosterEntryCount(String n) => find.descendant(of: find.byKey(const ValueKey('hub-roster')), matching: find.text(n));

void main() {
  test('opening discussions keeps the invitation count; /config without an account center reads as none', () {
    expect(CourseBadges.fromJson({'discussions': 2, 'invites_expiring': 3}).copyWith(discussions: 0).invitesExpiring, 3);
    expect(AppConfig.fromJson(const {}).accountCenterUrl, '');
    expect(AppConfig.fromJson(const {'account_center_url': 'https://a.example/'}).accountCenterUrl, 'https://a.example/');
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('staff at ${size.width.round()} px: the group counts the invitations about to expire once', (tester) async {
      final api = await signedInApi(routes());
      await bootApp(tester, api, location: '/courses/c1/live', size: size, settle: false);
      await pumpFrames(tester);
      expect(tester.widget<UBadge>(find.byKey(const ValueKey('nav-badge-學生與成績'))).count, 3);
    });
  }

  testWidgets('an archived course has no count on the group either', (tester) async {
    final api = await signedInApi(routes(archived: true));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('nav-badge-學生與成績')), findsNothing);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('staff on a phone (text ×$scale): the count shows on the roster entry of the hub', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await signedInApi(routes());
      await bootApp(tester, api, location: '/courses/c1/hub', size: const Size(360, 740), settle: false);
      await pumpFrames(tester);
      expect(rosterEntryCount('3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('nothing about to expire, or an archived course: no mark', (tester) async {
    for (final r in [routes(expiring: 0), routes(archived: true)]) {
      final api = await signedInApi(r);
      await bootApp(tester, api, location: '/courses/c1/hub', settle: false);
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('hub-roster')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('hub-roster')), matching: find.byType(Container)), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
