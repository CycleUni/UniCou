import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/auth/session.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/network/token_stores.dart';

import '../../helpers/fake_api.dart';

class MemoryKv implements SecureKeyValue {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

ProviderContainer containerFor(FakeApi api) {
  final c = ProviderContainer(overrides: api.overrides());
  addTearDown(c.dispose);
  return c;
}

Future<FakeResponse> me(RequestOptions _) async => json(meJson());
Future<FakeResponse> unauthorized(RequestOptions _) async => FakeResponse.error(401, 'common.errUnauthorized');

void main() {
  group('bootstrap (M1-F02)', () {
    test('tokens in memory only, after a reload: nothing in memory → signed out without a request', () async {
      final api = FakeApi({'GET /me': me});
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(api.requests, isEmpty);
    });

    test('same-origin web without the uc_session hint → straight to login', () async {
      final api = FakeApi({'GET /me': me}, store: WebTokenStore(sameOrigin: true, readCookieHints: () => 'other=1'));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(api.requests, isEmpty);
    });

    test('cross-origin web asks /me directly and lands signed in with the role', () async {
      final api = FakeApi({'GET /me': me}, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      final s = c.read(authStateProvider) as SignedIn;
      expect(s.role, GlobalRole.teacher);
      expect(s.displayName, '王老師');
      // The run now holds a session, so a later dropped access cookie is refreshed (refresh interceptor).
      expect(api.store.accessExpiresAt, isNotNull);
    });

    test('after a reload with a valid cookie, the cookie expiring later is refreshed, not shown as an error', () async {
      var expired = false;
      final api = FakeApi({
        'GET /me': me,
        'GET /me/home': (o) async =>
            expired && o.extra['refreshRetried'] != true ? FakeResponse.error(401, 'common.errUnauthorized') : json({'ok': true}),
        'POST /auth/refresh': (o) async => json({'access_expires_at': 99}),
      }, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expired = true;
      final res = await api.client.dio.get<dynamic>('/me/home');
      expect(res.data, {'ok': true});
      expect(api.calls('POST', '/auth/refresh'), hasLength(1));
      expect(c.read(authStateProvider), isA<SignedIn>());
    });

    test('expired access cookie: /me 401 → one refresh → /me again', () async {
      var meCalls = 0;
      final api = FakeApi({
        'GET /me': (o) async => ++meCalls == 1 ? FakeResponse.error(401, 'common.errUnauthorized') : json(meJson()),
        'POST /auth/refresh': (o) async => json({'access_expires_at': 1}),
      }, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedIn>());
      expect(api.calls('POST', '/auth/refresh'), hasLength(1));
    });

    test('no session on the API host: /me 401 and refresh 401 → signed out, no "session ended" notice', () async {
      final api = FakeApi({
        'GET /me': unauthorized,
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
      }, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(c.read(sessionNoticeProvider), isNull);
    });

    test('native: refresh from the keystore first, then /me with the new bearer', () async {
      final kv = MemoryKv()..values[NativeTokenStore.refreshKey] = 'rt-old';
      final api = FakeApi({
        'POST /auth/refresh': (o) async {
          expect(bodyOf(o)['refresh_token'], 'rt-old');
          return json({'access_token': 'at-new', 'refresh_token': 'rt-new', 'access_expires_at': 1});
        },
        'GET /me': (o) async {
          expect(o.headers['Authorization'], 'Bearer at-new');
          return json(meJson(role: 'student'));
        },
      }, store: NativeTokenStore(kv));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.student);
      expect(kv.values[NativeTokenStore.refreshKey], 'rt-new');
    });

    test('native: the refresh answer carries the account, so no /me', () async {
      final kv = MemoryKv()..values[NativeTokenStore.refreshKey] = 'rt-old';
      final api = FakeApi({
        'POST /auth/refresh': (o) async =>
            json({'access_token': 'at-new', 'refresh_token': 'rt-new', 'access_expires_at': 1, 'user': meJson(role: 'student')}),
      }, store: NativeTokenStore(kv));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.student);
      expect(api.calls('GET', '/me'), isEmpty);
    });

    test('native: a stored access token still in its hour skips the refresh', () async {
      final later = DateTime.now().add(const Duration(minutes: 30)).millisecondsSinceEpoch;
      final kv = MemoryKv()
        ..values[NativeTokenStore.refreshKey] = 'rt'
        ..values[NativeTokenStore.accessKey] = 'at-stored'
        ..values[NativeTokenStore.accessExpiresKey] = '$later';
      final api = FakeApi({
        'GET /me': (o) async {
          expect(o.headers['Authorization'], 'Bearer at-stored');
          return json(meJson());
        },
      }, store: NativeTokenStore(kv));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedIn>());
      expect(api.calls('POST', '/auth/refresh'), isEmpty);
    });

    test('native with a revoked refresh token → signed out and the keystore is cleared', () async {
      final kv = MemoryKv()..values[NativeTokenStore.refreshKey] = 'rt-old';
      final api = FakeApi({
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
      }, store: NativeTokenStore(kv));
      final c = containerFor(api);
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(kv.values, isEmpty);
    });

    test('an outage is not a logout: 503 throws and the state stays unknown', () async {
      final api = FakeApi({
        'GET /me': (o) async => FakeResponse.error(503, 'common.errUnavailable'),
      }, store: WebTokenStore(sameOrigin: false, readCookieHints: () => ''));
      final c = containerFor(api);
      final err = await failureOf(c.read(sessionProvider).bootstrap());
      expect(err?.code, 'common.errUnavailable');
      expect(c.read(authStateProvider), isA<AuthUnknown>());
    });
  });

  group('opened by Safe Exam Browser with a sign-in code (docs/05-seb-api.md §4)', () {
    ProviderContainer withCode(FakeApi api, String? code) {
      final c = ProviderContainer(overrides: [...api.overrides(), examLoginCodeProvider.overrideWithValue(code)]);
      addTearDown(c.dispose);
      return c;
    }

    test('the code is traded for a session; nothing else is asked first', () async {
      final api = FakeApi({
        'POST /seb/login': (o) async {
          expect(bodyOf(o)['code'], 'el1.x.y');
          return json({'access_token': 'at', 'refresh_token': 'rt', 'access_expires_at': 1, 'user': meJson()});
        },
      });
      final c = withCode(api, 'el1.x.y');
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedIn>());
      expect(api.store.accessToken, 'at');
      expect(api.calls('GET', '/me'), isEmpty);
    });

    test('a used or old code is no error: the usual start-up follows, and the code is tried once', () async {
      var tries = 0;
      final api = FakeApi({
        'POST /seb/login': (o) async {
          tries++;
          return FakeResponse.error(401, 'common.errUnauthorized');
        },
      });
      final c = withCode(api, 'el1.x.y');
      await c.read(sessionProvider).bootstrap();
      expect(c.read(authStateProvider), isA<SignedOut>());
      await c.read(sessionProvider).bootstrap();
      expect(tries, 1);
    });

    test('the session is exam-only: the account says which exam (§4.2)', () async {
      final api = FakeApi({
        'POST /seb/login': (o) async => json({
          'access_token': 'at',
          'refresh_token': 'rt',
          'access_expires_at': 1,
          'user': {
            ...meJson(role: 'student'),
            'exam_session': {'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000},
          },
        }),
      });
      final c = withCode(api, 'el1.x.y');
      await c.read(sessionProvider).bootstrap();
      final exam = (c.read(authStateProvider) as SignedIn).examSession!;
      expect((exam.activityId, exam.courseId, exam.endsAt.millisecondsSinceEpoch), ('a1', 'c1', 1000));
    });

    test('a short code typed in the exam browser starts the session (§4.3)', () async {
      final api = FakeApi({
        'POST /seb/short-login': (o) async {
          expect(bodyOf(o), containsPair('activity_id', 'a1'));
          expect(bodyOf(o), containsPair('code', 'ABCD-EFGH'));
          return json({
            'access_token': 'at',
            'refresh_token': 'rt',
            'access_expires_at': 1,
            'user': {
              ...meJson(role: 'student'),
              'exam_session': {'activity_id': 'a1', 'course_id': 'c1', 'ends_at': 1000},
            },
          });
        },
      });
      final c = containerFor(api);
      await c.read(sessionProvider).examShortLogin(activityId: 'a1', code: 'ABCD-EFGH');
      expect((c.read(authStateProvider) as SignedIn).examSession?.activityId, 'a1');
    });

    test('when the exam-only session ends, the "exam over" notice, not the sign-in one', () async {
      final api = FakeApi({
        'GET /activities/a1': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errExamSessionEnded'),
      });
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      c.read(sessionProvider);
      c
          .read(authStateProvider.notifier)
          .set(
            SignedIn(
              userId: 'u1',
              role: GlobalRole.student,
              displayName: 'S',
              examSession: ExamSession(activityId: 'a1', courseId: 'c1', endsAt: DateTime(2030)),
            ),
          );
      await failureOf(c.read(apiClientProvider).dio.get<void>('/activities/a1'));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(c.read(sessionNoticeProvider), SessionNotice.examEnded);
    });

    test('the code is read from the address the app was opened at', () {
      expect(examLoginCodeIn(Uri.parse('https://u.test/courses/c/activities/a?exam_login=el1.a.b')), 'el1.a.b');
      expect(examLoginCodeIn(Uri.parse('https://u.test/courses/c/activities/a')), isNull);
    });
  });

  group('sign-in and sign-out', () {
    test('login sends the client kind and stores bearer tokens', () async {
      final api = FakeApi({
        'POST /auth/login': (o) async {
          final b = bodyOf(o);
          expect(b['client'], 'native');
          return json({'access_token': 'at', 'refresh_token': 'rt', 'access_expires_at': 1, 'user': meJson(role: 'admin')});
        },
      });
      final c = containerFor(api);
      await c.read(sessionProvider).login(email: 'a@b.c', password: 'pw');
      expect((c.read(authStateProvider) as SignedIn).role, GlobalRole.admin);
      expect(api.store.accessToken, 'at');
    });

    test('login failure surfaces the AppError and stays signed out', () async {
      final api = FakeApi({'POST /auth/login': (o) async => FakeResponse.error(401, 'auth.errInvalidCredentials')});
      final c = containerFor(api);
      c.read(authStateProvider.notifier).set(const SignedOut());
      final err = await failureOf(c.read(sessionProvider).login(email: 'a@b.c', password: 'x'));
      expect(err, isA<AppError>());
      expect(err!.code, 'auth.errInvalidCredentials');
      expect(c.read(authStateProvider), isA<SignedOut>());
    });

    test('a failed mid-session refresh logs out with the "session ended" notice', () async {
      final api = FakeApi({
        'GET /courses': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
      });
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      c.read(sessionProvider);
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.teacher, displayName: 'T'));
      await failureOf(c.read(apiClientProvider).dio.get<void>('/courses'));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(c.read(sessionNoticeProvider), SessionNotice.ended);
      expect(api.store.accessToken, isNull);
    });

    test(
      'a session that ends on its own clears the outbox like sign-out, but keeps the exam draft and the undelivered proctoring backlog',
      () async {
        SharedPreferences.setMockInitialValues({
          'uc.v1.s.outbox.q1': '{}',
          'uc.v1.g.exam_monitor.q1': '{}',
          'uc.v1.g.exam_monitor_ack.q1': 's1:1',
          'uc.v1.g.exam_items.q1': '{}',
          'uc.v1.s.other_session_value': 'wiped',
          'uc_exam_draft_u1_q1': '{}',
          'uc.v1.g.device_id': 'd',
          'uc.v1.u.u1.class_reminders': '{}',
        });
        final api = FakeApi({
          'GET /courses': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
          'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
        });
        await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
        final c = containerFor(api);
        c.read(sessionProvider);
        c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S'));
        await failureOf(c.read(apiClientProvider).dio.get<void>('/courses'));
        for (var i = 0; i < 5; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(c.read(authStateProvider), isA<SignedOut>());
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), {
          'uc_exam_draft_u1_q1',
          'uc.v1.g.device_id',
          'uc.v1.u.u1.class_reminders',
          'uc.v1.g.exam_monitor.q1',
          'uc.v1.g.exam_monitor_ack.q1',
          'uc.v1.g.exam_items.q1',
        });
      },
    );

    test('an explicit logout drops the exam acknowledgement and started-run marks; a session end keeps them', () async {
      SharedPreferences.setMockInitialValues({
        'uc.v1.g.exam_monitor_ack.q1': 'u1:1',
        'uc.v1.g.exam_items.q1': '{}',
        'uc.v1.g.exam_monitor.q1': '{}',
        'uc.v1.u.u1.exam_started.q1': '1',
        'uc.v1.u.u1.class_reminders': '{}',
      });
      final api = FakeApi({'POST /auth/logout': (o) async => const FakeResponse(204)});
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S'));
      await c.read(sessionProvider).logout();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'uc.v1.g.exam_monitor.q1', 'uc.v1.u.u1.class_reminders'});
    });

    test('deleting in the account center: the session that ends afterwards takes the user\'s own data with it', () async {
      SharedPreferences.setMockInitialValues({
        'uc.v1.u.u1.class_reminders': '{}',
        'uc.v1.u.u2.class_reminders': '{}',
        'uc_exam_draft_u1_q1': '{}',
      });
      final api = FakeApi({
        'GET /courses': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
      });
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      final s = c.read(sessionProvider);
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S'));
      await s.deletionRequested();
      await failureOf(c.read(apiClientProvider).dio.get<void>('/courses'));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(c.read(authStateProvider), isA<SignedOut>());
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'uc.v1.u.u2.class_reminders'});
    });

    test('a session that ends without a deletion request keeps the user\'s own data', () async {
      SharedPreferences.setMockInitialValues({'uc.v1.u.u1.class_reminders': '{}', 'uc_exam_draft_u1_q1': '{}'});
      final api = FakeApi({
        'GET /courses': (o) async => FakeResponse.error(401, 'auth.errTokenExpired'),
        'POST /auth/refresh': (o) async => FakeResponse.error(401, 'auth.errSessionRevoked'),
      });
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      c.read(sessionProvider);
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S'));
      await failureOf(c.read(apiClientProvider).dio.get<void>('/courses'));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'uc.v1.u.u1.class_reminders', 'uc_exam_draft_u1_q1'});
    });

    test('logout calls the API, clears tokens and signs out even if the call fails', () async {
      final api = FakeApi({'POST /auth/logout': (o) async => FakeResponse.error(503, 'common.errUnavailable')});
      await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
      final c = containerFor(api);
      c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.teacher, displayName: 'T'));
      await c.read(sessionProvider).logout();
      expect(c.read(authStateProvider), isA<SignedOut>());
      expect(api.store.accessToken, isNull);
      expect(api.calls('POST', '/auth/logout'), hasLength(1));
    });

    test('logout, logout-all and account deletion wipe the local exam drafts', () async {
      for (final how in ['logout', 'logoutAll', 'deleteAccount']) {
        SharedPreferences.setMockInitialValues({'uc_exam_draft_u1_a1': '{}', 'uc_exam_draft_u1_a2': '{}', 'other': 'keep'});
        final api = FakeApi({
          'POST /auth/logout': (o) async => const FakeResponse(204),
          'POST /auth/logout-all': (o) async => const FakeResponse(204),
          'DELETE /me': (o) async => const FakeResponse(204),
        });
        await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
        final c = containerFor(api);
        c.read(authStateProvider.notifier).set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'S'));
        final s = c.read(sessionProvider);
        await switch (how) {
          'logout' => s.logout(),
          'logoutAll' => s.logoutAll(),
          _ => s.deleteAccount(),
        };
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), {'other'}, reason: how);
      }
    });
  });
}
