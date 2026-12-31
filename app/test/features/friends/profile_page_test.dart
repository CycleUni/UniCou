import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'friends_social_test.dart' show extras, meWith, passToken, profileJson;

const _phone = Size(390, 844);
const _wide = Size(1280, 900);

Finder _key(String k) => find.byKey(ValueKey(k));

/// The page as [relationship] sees it; `signedOut` boots without a session.
Future<FakeApi> _open(
  WidgetTester tester, {
  String relationship = 'signedOut',
  bool open = true,
  bool week = true,
  String visibility = 'friends',
  String? name,
  String location = '/@lin.wei',
  Size size = _phone,
}) async {
  final routes = <String, Future<FakeResponse> Function(RequestOptions)>{
    'GET /users/@lin.wei': (o) async =>
        json({...profileJson(relationship: relationship, open: open, timetable: week), 'display_name': ?name}),
  };
  final api = relationship == 'signedOut'
      ? FakeApi(routes)
      : await signedInApi({...courseRoutes(), ...routes}, me: meWith(visibility: visibility));
  await bootApp(tester, api, location: location, size: size, extra: extras());
  return api;
}

void main() {
  group('top bar', () {
    for (final week in [true, false]) {
      testWidgets('signed out, week $week: no button at the top, one way to sign in', (tester) async {
        await _open(tester, week: week);
        expect(_key('profile-home'), findsNothing);
        expect(find.byIcon(AppIcons.logIn), findsNothing);
        expect(_key('profile-login'), findsOneWidget);
      });
    }

    testWidgets('signed in from a link: the way home', (tester) async {
      await _open(tester, relationship: 'none');
      expect(_key('profile-home'), findsOneWidget);
    });
  });

  group('with a week', () {
    testWidgets('phone: the person above the week, the action in reach below it', (tester) async {
      await _open(tester);
      final week = tester.getRect(_key('profile-timetable'));
      expect(tester.getRect(_key('profile-name')).bottom, lessThan(week.top));
      expect(tester.getRect(_key('profile-login')).top, greaterThanOrEqualTo(week.bottom));
      expect(tester.getRect(_key('profile-login')).bottom, lessThanOrEqualTo(_phone.height));
      expect(week.height, greaterThan(_phone.height * 0.6));
    });

    testWidgets('wide: the action is at the end of the name, without a bar', (tester) async {
      await _open(tester, size: _wide);
      expect(_key('profile-bar'), findsNothing);
      expect(tester.getRect(_key('profile-login')).bottom, lessThan(tester.getRect(_key('profile-timetable')).top));
      expect(tester.getRect(_key('profile-login')).right, _wide.width - 16);
    });

    testWidgets('a phone on its side has no bar either', (tester) async {
      await _open(tester, size: const Size(740, 360));
      expect(_key('profile-bar'), findsNothing);
      expect(tester.getRect(_key('profile-timetable')).height, greaterThan(150));
    });

    testWidgets('friends: a tag and no bar', (tester) async {
      await _open(tester, relationship: 'friends');
      expect(find.text('好友'), findsOneWidget);
      expect(_key('profile-bar'), findsNothing);
    });

    testWidgets('a reload that fails shows the error without the action', (tester) async {
      var fail = false;
      final api = FakeApi({
        'GET /users/@lin.wei': (o) async =>
            fail ? FakeResponse.error(404, 'common.errNotFound') : json(profileJson(relationship: 'signedOut')),
      });
      final c = await bootApp(tester, api, location: '/@lin.wei', extra: extras());
      expect(_key('profile-bar'), findsOneWidget);
      fail = true;
      c.invalidate(publicProfileProvider('lin.wei'));
      await tester.pumpAndSettle();
      expect(_key('profile-not-found'), findsOneWidget);
      expect(_key('profile-bar'), findsNothing);
    });
  });

  group('without a week', () {
    for (final size in [_phone, _wide]) {
      testWidgets('a stranger sees the person in the middle, nothing about a week ($size)', (tester) async {
        await _open(tester, week: false, size: size);
        expect(find.textContaining('課表'), findsNothing);
        expect(tester.getCenter(_key('profile-name')).dx, closeTo(size.width / 2, 1));
        expect(tester.getCenter(_key('profile-login')).dx, closeTo(size.width / 2, 1));
      });
    }

    testWidgets('a friend is told that it is not public', (tester) async {
      await _open(tester, relationship: 'friends', week: false);
      expect(find.text('此使用者的課表未公開'), findsOneWidget);
    });

    testWidgets('a visible week with no classes says so', (tester) async {
      final api = FakeApi({
        'GET /users/@lin.wei': (o) async {
          final p = profileJson(relationship: 'signedOut');
          return json({
            ...p,
            'timetable': {...p['timetable'] as Map<String, dynamic>, 'courses': <Object>[]},
          });
        },
      });
      await bootApp(tester, api, location: '/@lin.wei', extra: extras());
      expect(find.text('此使用者的課表目前沒有課程'), findsOneWidget);
      expect(_key('profile-timetable'), findsNothing);
    });
  });

  group('signed out, requests closed', () {
    testWidgets('no sign-in that would lead nowhere', (tester) async {
      await _open(tester, open: false);
      expect(find.text('此使用者僅接受當面掃碼加入'), findsOneWidget);
      expect(_key('profile-login'), findsNothing);
    });

    testWidgets('a pass in the link still works', (tester) async {
      await _open(tester, open: false, location: '/@lin.wei?pass=$passToken');
      expect(_key('profile-login'), findsOneWidget);
      expect(find.text('此使用者僅接受當面掃碼加入'), findsNothing);
    });
  });

  group('own page', () {
    for (final (visibility, text) in [
      ('private', '這是你的個人頁面。你的課表目前只有你看得到。'),
      ('friends', '這是你的個人頁面。你的課表目前只有好友看得到。'),
      ('public', '這是你的個人頁面。任何取得連結的人都看得到你的課表。'),
    ]) {
      testWidgets('says who sees the week: $visibility', (tester) async {
        await _open(tester, relationship: 'self', visibility: visibility);
        expect(find.text(text), findsOneWidget);
        expect(_key('profile-menu'), findsNothing);
      });
    }

    testWidgets('copies the link', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _open(tester, relationship: 'self');
      await tester.tap(_key('profile-copy-link'));
      await tester.pumpAndSettle();
      expect(copied, 'https://unicou.test/@lin.wei');
      expect(find.text('已複製'), findsOneWidget);
    });
  });

  group('a long name with large text on a small phone', () {
    for (final relationship in ['signedOut', 'incoming', 'self', 'friends']) {
      for (final week in [true, false]) {
        testWidgets('$relationship, week $week: fits', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          const name = '歐陽亞歷山大．克里斯多福．馮．霍亨索倫';
          await _open(tester, relationship: relationship, week: week, name: name, size: const Size(360, 640));
          // An overflow fails the test by itself.
          final text = tester.renderObject<RenderParagraph>(find.descendant(of: _key('profile-name'), matching: find.byType(RichText)));
          expect(text.didExceedMaxLines, isFalse);
          if (week) expect(tester.getRect(_key('profile-timetable')).height, greaterThan(100));
        });
      }
    }
  });
}
