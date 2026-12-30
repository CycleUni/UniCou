import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/push/push_messaging.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/onboarding/welcome_page.dart';
import 'package:unicou_app/features/onboarding/welcome_scene.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/fake_push.dart';
import '../../layout/layout_matrix.dart' show loadLayoutFonts;

/// SDD §22.33: the welcome page a brand-new student account gets at its first sign-in.

const _fresh = 'fcm-token-bbbbbbbbbbbbbbbbbbbb';

Finder _key(String k) => find.byKey(ValueKey(k));
final _page = _key('welcome-page');

/// The first step's title: the brand's word is drawn, so it is found by what is read out.
Finder _title(String text) =>
    find.descendant(of: _key('welcome-title'), matching: find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == text));

/// A backend whose sign-ins answer with [status] and a [role] account; [sent] collects the teacher applications and
/// [registered] the push tokens.
class _Backend {
  _Backend({int status = 201, String role = 'student', FakeResponse? applyAnswer}) {
    api = FakeApi({
      ...courseRoutes(),
      'GET /me': (o) async => json(me),
      'POST /auth/login': (o) async {
        logins++;
        me = meJson(role: role, name: '林同學');
        if (logins > 1) me = {...me, 'id': 'u$logins'};
        return FakeResponse(logins > 1 ? secondStatus : status, {'access_token': 'at', 'refresh_token': 'rt', 'user': me});
      },
      'POST /auth/logout': (o) async => const FakeResponse(204, null),
      'DELETE /me/push-tokens/$_fresh': (o) async => const FakeResponse(204, null),
      // The fake hands out a new token once one is dropped, as at a start signed out.
      'PUT /me/push-tokens/$_fresh': (o) async {
        registered.add(_fresh);
        return json({'ok': true});
      },
      'POST /me/teacher-application': (o) async {
        sent.add(bodyOf(o));
        if (applyAnswer != null) return applyAnswer;
        me = meJson(role: 'teacher', name: '林同學');
        return json({'status': 'approved', 'application': null}, 201);
      },
    });
  }

  late final FakeApi api;
  Map<String, dynamic> me = meJson(role: 'student');
  int logins = 0;
  int secondStatus = 200;
  final sent = <Map<String, dynamic>>[];
  final registered = <String>[];
}

Future<ProviderContainer> _signIn(
  WidgetTester tester,
  _Backend backend, {
  FakePushMessaging? push,
  String? location,
  Size size = const Size(390, 844),
  LanguagePref language = LanguagePref.zhTw,
}) async {
  backend.api.language = language;
  final c = await bootApp(
    tester,
    backend.api,
    location: location,
    size: size,
    extra: [if (push != null) pushMessagingProvider.overrideWithValue(push)],
  );
  await _login(tester, c);
  return c;
}

Future<void> _login(WidgetTester tester, ProviderContainer c) async {
  final done = c.read(sessionProvider).login(email: 'u1@example.edu', password: 'password123');
  await tester.pumpAndSettle();
  await done;
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

SignedIn _me(ProviderContainer c) => c.read(authStateProvider) as SignedIn;

bool _enabled(WidgetTester tester, String key) => tester.widget<UButton>(_key(key)).onPressed != null;

/// A phone that has not been asked about notifications yet.
FakePushMessaging _newPhone() => FakePushMessaging()..undetermined = true;

class _StuckPush extends FakePushMessaging {
  @override
  Future<bool> init() => Completer<bool>().future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a new student is asked once; finishing as a student sends nothing', (tester) async {
    final backend = _Backend();
    final c = await _signIn(tester, backend);
    expect(currentPath(c), '/home');
    expect(_page, findsOneWidget);
    expect(_title('歡迎使用 UniCou'), findsOneWidget);
    expect(_key('welcome-back'), findsNothing);

    // No push on this device: straight to the question.
    await _tap(tester, 'welcome-next');
    expect(find.text('你是學生還是教師？'), findsOneWidget);
    expect(_enabled(tester, 'welcome-finish'), isFalse);
    await _tap(tester, 'welcome-role-student');
    expect(_page, findsOneWidget, reason: 'selecting only selects');
    await _tap(tester, 'welcome-finish');
    expect(_page, findsNothing);
    expect(backend.sent, isEmpty);
    expect(_me(c).welcome, isFalse);

    c.read(routerProvider).go('/me/profile');
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(_page, findsNothing);
  });

  testWidgets('push that never starts holds nobody on the first step', (tester) async {
    final backend = _Backend();
    await _signIn(tester, backend, push: _StuckPush());
    // Settling does not wait for a timer without frames.
    expect(_enabled(tester, 'welcome-next'), isFalse);
    await tester.pump(WelcomePage.pushTimeout);
    expect(_enabled(tester, 'welcome-next'), isTrue);
    await _tap(tester, 'welcome-next');
    expect(find.text('你是學生還是教師？'), findsOneWidget);
  });

  testWidgets('a teacher needs the tick and the dialog; then Home, as a teacher', (tester) async {
    final backend = _Backend();
    final c = await _signIn(tester, backend);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-role-teacher');
    expect(find.textContaining('30 天'), findsOneWidget);
    expect(find.textContaining('7 天'), findsOneWidget);
    expect(_enabled(tester, 'welcome-become-teacher'), isFalse);
    await _tap(tester, 'teacher-consent-tick');
    expect(backend.sent, isEmpty);

    await _tap(tester, 'welcome-become-teacher');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(backend.sent, isEmpty);
    expect(_page, findsOneWidget);

    await _tap(tester, 'welcome-become-teacher');
    await tester.tap(_key('confirm-ok'));
    await tester.pumpAndSettle();
    expect(backend.sent, [
      {'school_id': null},
    ]);
    expect(_page, findsNothing);
    expect(find.text('教師身分已啟用，現在可建立課程'), findsOneWidget);
    expect(_me(c).role, GlobalRole.teacher);
    expect(currentPath(c), '/home');
  });

  testWidgets('a failure is shown and the page stays', (tester) async {
    final backend = _Backend(applyAnswer: FakeResponse.error(409, 'users.errTeacherApplicationPending'));
    final c = await _signIn(tester, backend);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-role-teacher');
    await _tap(tester, 'teacher-consent-tick');
    await _tap(tester, 'welcome-become-teacher');
    await tester.tap(_key('confirm-ok'));
    await tester.pumpAndSettle();
    expect(find.text('你已有一筆審核中的教師申請，請等候結果或先撤回'), findsOneWidget);
    expect(_page, findsOneWidget);
    expect(_me(c).welcome, isTrue);
    expect(_enabled(tester, 'welcome-become-teacher'), isTrue);
  });

  testWidgets('system back and Esc go to the previous step, and never leave the page', (tester) async {
    await _signIn(tester, _Backend(), push: _newPhone());
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-notify-later');
    expect(_key('welcome-role-student'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_key('welcome-notify-later'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_title('歡迎使用 UniCou'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_page, findsOneWidget);
    expect(_title('歡迎使用 UniCou'), findsOneWidget);

    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-back');
    expect(_title('歡迎使用 UniCou'), findsOneWidget);
  });

  testWidgets('no prompt until the button; turning on asks, registers and goes on', (tester) async {
    final push = _newPhone();
    final backend = _Backend();
    await _signIn(tester, backend, push: push);
    expect(push.permissionRequests, 0);
    await _tap(tester, 'welcome-next');
    expect(push.permissionRequests, 0);
    await _tap(tester, 'welcome-notify-on');
    expect(push.permissionRequests, 1);
    expect(backend.registered, [_fresh]);
    expect(_key('welcome-role-student'), findsOneWidget);
    // Allowed now: back goes to the first step.
    await _tap(tester, 'welcome-back');
    expect(_title('歡迎使用 UniCou'), findsOneWidget);
  });

  testWidgets('refused at the prompt: on to the question all the same, and not asked again', (tester) async {
    final push = _newPhone()..permitted = false;
    final backend = _Backend();
    await _signIn(tester, backend, push: push);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-notify-on');
    expect(_key('welcome-role-student'), findsOneWidget);
    await _tap(tester, 'welcome-role-student');
    await _tap(tester, 'welcome-finish');
    expect(push.permissionRequests, 1);
    expect(backend.registered, isEmpty);
  });

  testWidgets('"not now": no prompt after the page either, for the rest of this launch', (tester) async {
    final push = _newPhone();
    await _signIn(tester, _Backend(), push: push);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-notify-later');
    await _tap(tester, 'welcome-role-student');
    await _tap(tester, 'welcome-finish');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(push.permissionRequests, 0);
  });

  testWidgets('already allowed: the step is skipped and the token registered while the page shows', (tester) async {
    final push = FakePushMessaging();
    final backend = _Backend();
    await _signIn(tester, backend, push: push);
    expect(_page, findsOneWidget);
    expect(backend.registered, [_fresh]);
    await _tap(tester, 'welcome-next');
    expect(_key('welcome-role-student'), findsOneWidget);
    expect(push.permissionRequests, 0);
  });

  testWidgets('refused in the system: no button that does nothing', (tester) async {
    final push = FakePushMessaging()..permitted = false;
    await _signIn(tester, _Backend(), push: push);
    await _tap(tester, 'welcome-next');
    expect(_key('welcome-notify-blocked'), findsOneWidget);
    expect(_key('welcome-notify-on'), findsNothing);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-role-student');
    await _tap(tester, 'welcome-finish');
    expect(push.permissionRequests, 0);
  });

  testWidgets('a browser: the step offers the button, with the account page as the later way', (tester) async {
    final push = _newPhone()..promptsOnSignIn = false;
    final backend = _Backend();
    await _signIn(tester, backend, push: push);
    await _tap(tester, 'welcome-next');
    expect(find.text('之後可在「帳號 › 通知」開啟。'), findsOneWidget);
    await _tap(tester, 'welcome-notify-on');
    expect(push.permissionRequests, 1);
    expect(backend.registered, [_fresh]);
  });

  for (final (name, status, role) in [('an existing account', 200, 'student'), ('a new teacher (school sign-in)', 201, 'teacher')]) {
    testWidgets('$name is not asked, and is prompted for notifications as before', (tester) async {
      final push = _newPhone();
      await _signIn(
        tester,
        _Backend(status: status, role: role),
        push: push,
      );
      expect(_page, findsNothing);
      expect(push.permissionRequests, 1);
    });
  }

  testWidgets('signed out while open: no error, and the next account is prompted as before', (tester) async {
    final push = _newPhone();
    final c = await _signIn(tester, _Backend(), push: push);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-notify-later');
    final done = c.read(sessionProvider).logout();
    await tester.pumpAndSettle();
    await done;
    expect(_page, findsNothing);
    expect(tester.takeException(), isNull);

    await _login(tester, c);
    expect(_page, findsNothing);
    expect(push.permissionRequests, 1);
  });

  testWidgets('a link followed at first sign-in opens as usual; the page waits for Home', (tester) async {
    final c = await _signIn(tester, _Backend(), location: '/login?from=%2Fcourses%2Fjoin');
    expect(currentPath(c), '/courses/join');
    expect(_page, findsNothing);
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(_page, findsOneWidget);
  });

  testWidgets('a link that arrives while the page is open is not blocked', (tester) async {
    final c = await _signIn(tester, _Backend());
    c.read(routerProvider).go('/me/profile');
    await tester.pumpAndSettle();
    expect(_key('profile-name'), findsOneWidget);
    expect(_page, findsNothing);
    expect(tester.takeException(), isNull);
    expect(_me(c).welcome, isFalse);
  });

  testWidgets('a check-in link that arrives while the page is open is in front at once; the page is behind it', (tester) async {
    final c = await _signIn(tester, _Backend());
    c.read(routerProvider).go('/courses/c1/attendance/check-in');
    await pumpFrames(tester);
    expect(topPath(c), '/courses/c1/attendance/check-in');
    expect(_page, findsNothing);
    expect(_me(c).welcome, isTrue);
    // Back on the tabs, the page is still there.
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(_page, findsOneWidget);
  });

  testWidgets('a link to a page of the tabs waits under the page, not lost', (tester) async {
    final c = await _signIn(tester, _Backend());
    c.read(routerProvider).go('/courses/join');
    await tester.pumpAndSettle();
    expect(_page, findsOneWidget);
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-role-student');
    await _tap(tester, 'welcome-finish');
    expect(currentPath(c), '/courses/join');
  });

  WelcomeSceneKind? scene(WidgetTester tester) => tester.widgetList<WelcomeScene>(find.byType(WelcomeScene)).firstOrNull?.kind;

  testWidgets('a phone: a scene above the first two steps, not read out; the roles have their own pictures', (tester) async {
    final handle = tester.ensureSemantics();
    await _signIn(tester, _Backend(), push: _newPhone());
    expect(scene(tester), WelcomeSceneKind.about);
    expect(find.text('簽到成功'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('簽到成功')), findsNothing);
    expect(tester.getBottomLeft(find.byType(WelcomeScene)).dy, lessThan(tester.getTopLeft(_key('welcome-title')).dy));
    await _tap(tester, 'welcome-next');
    expect(scene(tester), WelcomeSceneKind.notifications);
    await _tap(tester, 'welcome-notify-later');
    expect(scene(tester), isNull);
    expect(find.byType(WelcomeRolePicture), findsNWidgets(2));
    expect(tester.getBottomLeft(_key('welcome-finish')).dy, 844 - 24, reason: 'in reach of a thumb');
    handle.dispose();
  });

  testWidgets('a wide window: the scene is beside the step and follows the chosen role', (tester) async {
    await _signIn(tester, _Backend(), size: const Size(1440, 900));
    expect(tester.getTopRight(find.byType(WelcomeScene)).dx, lessThan(tester.getTopLeft(_key('welcome-title')).dx));
    await _tap(tester, 'welcome-next');
    await _tap(tester, 'welcome-role-student');
    expect(scene(tester), WelcomeSceneKind.student);
    await _tap(tester, 'welcome-role-teacher');
    expect(scene(tester), WelcomeSceneKind.teacher);
    final card = tester.getSize(_key('welcome-role-teacher')).width;
    expect(tester.getSize(find.byType(WelcomeRolePicture).last).width, card - 4, reason: 'all of the card inside its frame');
  });

  testWidgets('the cards come in one after another, and are simply there with reduced motion', (tester) async {
    Future<double> firstFrame({required bool reduced}) async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          locale: const Locale('zh'),
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: const WelcomeScene(WelcomeSceneKind.about),
          ),
        ),
      );
      final last = find.descendant(of: find.byType(WelcomeScene), matching: find.byType(FadeTransition)).last;
      return tester.widget<FadeTransition>(last).opacity.value;
    }

    expect(await firstFrame(reduced: false), 0);
    await tester.pumpAndSettle();
    expect(await firstFrame(reduced: true), 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: every step is readable and labelled', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final handle = tester.ensureSemantics();
      await _signIn(tester, _Backend(), push: _newPhone());
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      expect(find.bySemanticsLabel('第 1 步，共 3 步'), findsOneWidget);
      await check();
      await _tap(tester, 'welcome-next');
      await check();
      await _tap(tester, 'welcome-notify-later');
      await _tap(tester, 'welcome-role-teacher');
      await check();
      handle.dispose();
    });
  }

  for (final (language, title) in [(LanguagePref.zhTw, '歡迎使用 UniCou'), (LanguagePref.en, 'Welcome to UniCou')]) {
    for (final (screen, size) in [
      ('a small phone', Size(320, 568)),
      ('a phone on its side', Size(844, 390)),
      ('a tablet', Size(820, 1180)),
      ('a tablet on its side', Size(1180, 820)),
      ('a desktop', Size(1440, 900)),
    ]) {
      testWidgets('${language.name}: every step fits $screen at twice the text size', (tester) async {
        await tester.runAsync(loadLayoutFonts);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final handle = tester.ensureSemantics();
        await _signIn(tester, _Backend(), push: _newPhone(), size: size, language: language);
        expect(_title(title), findsOneWidget);
        await _tap(tester, 'welcome-next');
        await _tap(tester, 'welcome-notify-later');
        await _tap(tester, 'welcome-role-teacher');
        await _tap(tester, 'teacher-consent-tick');
        await tester.ensureVisible(_key('welcome-become-teacher'));
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.takeException(), isNull);
        handle.dispose();
      });
    }
  }
}
