import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/exam/exam_monitor.dart';
import 'package:unicou_app/features/exam/monitor_device.dart';
import 'package:unicou_app/features/exam/monitor_signals.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_fixtures.dart';

LiveEnvelope ev(String type, Map<String, dynamic> data) => LiveEnvelope(type: type, seq: 1, ts: 0, data: data);

const monitoredExam = {'shuffle_items': false, 'shuffle_options': false, 'multi_scoring': 'all_or_nothing', 'monitor': true};

Map<String, Object?> eventJson(String id, {String kind = 'leave', String user = 's1', int duration = 3000, bool suspicious = false}) => {
  'id': id,
  'kind': kind,
  'user_id': user,
  'display_name': user == 's1' ? '學生甲' : '學生乙',
  'seat_no': user == 's1' ? 1 : 2,
  'student_no': user == 's1' ? 'A001' : 'A002',
  'received_at': DateTime.utc(2026, 12, 4, 2, 0, 5).millisecondsSinceEpoch,
  'left_at': kind == 'leave' ? DateTime.utc(2026, 12, 4, 2, 0, 0).millisecondsSinceEpoch : null,
  'returned_at': kind == 'leave' ? DateTime.utc(2026, 12, 4, 2, 0, 0).millisecondsSinceEpoch + duration : null,
  'duration_ms': kind == 'leave' ? duration : null,
  'suspicious': kind == 'multi_device' || suspicious,
  'device_count': kind == 'multi_device' ? 2 : null,
  'client': 'web',
};

Map<String, Object?> viewJson({String status = 'open', bool enabled = true, List<Map<String, Object?>>? events, int? s3AwaySince}) => {
  'activity_id': 'q1',
  'run_no': 1,
  'status': status,
  'enabled': enabled,
  'suspicious_after_ms': 5000,
  'summary': {'roster': 3, 'not_entered': 1, 'entered': 2, 'submitted': 1, 'suspicious': 2, 'away_now': 0},
  'students': [
    {
      'user_id': 's1',
      'display_name': '學生甲',
      'seat_no': 1,
      'student_no': 'A001',
      'state': 'submitted',
      'away_since': null,
      'devices': [
        {'client': 'web', 'os': 'windows', 'browser': 'chrome'},
        {'client': 'ios', 'os': 'ios', 'browser': null},
      ],
      'leave_count': 2,
      'suspicious_count': 2,
      'away_ms': 11000,
      'device_count': 2,
      'last_event_at': 1,
      'removed': false,
    },
    {
      'user_id': 's2',
      'display_name': '學生乙',
      'seat_no': 2,
      'student_no': 'A002',
      'state': 'in_progress',
      'away_since': null,
      'devices': [
        {'client': 'android', 'os': 'android', 'browser': null},
      ],
      'leave_count': 3,
      'suspicious_count': 0,
      'away_ms': 4000,
      'device_count': 1,
      'last_event_at': 1,
      'removed': false,
    },
    {
      'user_id': 's3',
      'display_name': '學生丙',
      'seat_no': 3,
      'student_no': 'A003',
      'state': s3AwaySince == null ? 'not_entered' : 'in_progress',
      'away_since': s3AwaySince,
      'devices': <Object>[],
      'leave_count': 0,
      'suspicious_count': 0,
      'away_ms': 0,
      'device_count': 0,
      'last_event_at': null,
      'removed': false,
    },
  ],
  'events':
      events ??
      [
        eventJson('e3', kind: 'multi_device'),
        eventJson('e2', duration: 8000, suspicious: true),
        eventJson('e1', user: 's2', duration: 1500),
      ],
  'truncated': false,
};

Map<String, Object?> myResponse() => {
  'source': 'live',
  'phase': 'open',
  'run_no': 1,
  'answer_mode': 'individual',
  'submission': submissionJson(),
  'results': <Object>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('device type (T-EXAM-12)', () {
    const win = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36';
    const edge = '$win Edg/131.0';
    const mac = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15';
    const iphoneChrome =
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0 Mobile/15E148 Safari/604.1';
    const android =
        'Mozilla/5.0 (Linux; Android 14; SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/26.0 Chrome/122.0 Mobile Safari/537.36';
    const firefox = 'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0';
    const cros = 'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36';

    test('families out of the user agent (Edge before Chrome before Safari; iPadOS reports as a Mac)', () {
      expect((monitorOsOf(win), monitorBrowserOf(win)), ('windows', 'chrome'));
      expect((monitorOsOf(edge), monitorBrowserOf(edge)), ('windows', 'edge'));
      expect((monitorOsOf(mac), monitorBrowserOf(mac)), ('macos', 'safari'));
      expect(monitorOsOf(mac, maxTouchPoints: 5), 'ios');
      expect((monitorOsOf(iphoneChrome), monitorBrowserOf(iphoneChrome)), ('ios', 'chrome'));
      expect((monitorOsOf(android), monitorBrowserOf(android)), ('android', 'samsung'));
      expect((monitorOsOf(firefox), monitorBrowserOf(firefox)), ('linux', 'firefox'));
      expect(monitorOsOf(cros), 'chromeos');
      expect((monitorOsOf('curl/8'), monitorBrowserOf('curl/8')), ('other', 'other'));
    });

    test('labels follow the viewer locale (Chinese unchanged, English fallback and list join)', () {
      final zh = lookupAppLocalizations(const Locale('zh', 'TW'));
      final en = lookupAppLocalizations(const Locale('en'));
      // Product names read the same in both locales; the Chinese output is the historical one.
      for (final l10n in [zh, en]) {
        expect(monitorDeviceLabel(l10n, client: 'web', os: 'windows', browser: 'chrome'), 'Web · Windows · Chrome');
        expect(monitorDeviceLabel(l10n, client: 'web', os: 'macos', browser: 'safari'), 'Web · macOS · Safari');
        expect(monitorDeviceLabel(l10n, client: 'web', os: 'android', browser: 'samsung'), 'Web · Android · Samsung Internet');
        expect(monitorDeviceLabel(l10n, client: 'ios', os: 'ios'), 'iOS App');
        expect(monitorDeviceLabel(l10n, client: 'android'), 'Android App');
        // Unknown OS / browser families are left out, never shown raw.
        expect(monitorDeviceLabel(l10n, client: 'web', os: 'other', browser: 'other'), 'Web');
        expect(monitorDeviceLabel(l10n, client: 'web', os: 'beos', browser: 'netscape'), 'Web');
      }
      // An unknown client falls back per locale.
      expect(monitorDeviceLabel(zh), '—');
      expect(monitorDeviceLabel(zh, client: 'other', os: 'other'), '—');
      expect(monitorDeviceLabel(en), 'Unknown device');
      expect(monitorDeviceLabel(en, client: 'other', os: 'other'), 'Unknown device');
      // Several device types join per locale.
      const student = MonitorStudent(
        userId: 's1',
        displayName: 'A',
        devices: [
          MonitorDeviceInfo(client: 'web', os: 'windows', browser: 'chrome'),
          MonitorDeviceInfo(client: 'ios', os: 'ios'),
        ],
      );
      expect(student.deviceLabel(zh), 'Web · Windows · Chrome、iOS App');
      expect(student.deviceLabel(en), 'Web · Windows · Chrome, iOS App');
    });
  });

  group('ExamMonitorReporter (S-EXAM-03)', () {
    late int now;
    late List<Map<String, Object?>> sent;
    late Object? fail;

    ExamMonitorReporter reporter() => ExamMonitorReporter(
      activityId: 'q1',
      userId: 's1',
      runNo: 1,
      deviceId: 'dev-a',
      device: (client: 'web', os: 'windows', browser: 'chrome'),
      clock: () => now,
      elapsed: () => 0,
      listen: false,
      send: (body) async {
        if (fail != null) throw fail!;
        sent.add(body);
      },
    );

    /// Without the beats (exam_monitor_reporter_test.dart).
    List<Object?> kinds() => [
      for (final b in sent)
        for (final e in b['events']! as List<Object?>)
          if ((e! as Map)['kind'] != 'beat') (e as Map)['kind'],
    ];

    setUp(() {
      now = 1000;
      sent = [];
      fail = null;
    });

    test('open on start with the device type; away when leaving, one leave with both times when back', () async {
      final m = reporter();
      await m.start();
      expect(sent.single, allOf(containsPair('device_id', 'dev-a'), containsPair('client', 'web'), containsPair('os', 'windows')));
      expect(sent.single, containsPair('browser', 'chrome'));
      expect(sent.single.keys, isNot(contains('user_agent')));
      expect(kinds(), ['open']);
      now = 2000;
      m.onLifecycle(AppLifecycleState.hidden);
      m.onLifecycle(AppLifecycleState.paused); // still the same leave
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'away']);
      now = 9000;
      m.onLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      final leave = (sent.last['events']! as List<Object?>).single! as Map;
      expect(leave, containsPair('kind', 'leave'));
      expect(leave['left_at'], 2000);
      expect(leave['returned_at'], 9000);
      expect(m.pending, isEmpty);
      m.dispose();
    });

    test('weak network: kept (and persisted) until the server is reachable, then sent once', () async {
      fail = const AppError.network();
      final m = reporter();
      await m.start();
      now = 2000;
      m.onLifecycle(AppLifecycleState.hidden);
      now = 4000;
      m.onLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(m.pending.map((e) => e['kind']), ['open', 'leave']);
      final saved = jsonDecode((await SharedPreferences.getInstance()).getString('uc.v1.g.exam_monitor.q1')!) as Map<String, dynamic>;
      expect((saved['events'] as List).length, 2);

      fail = null;
      m.onOnline();
      await Future<void>.delayed(Duration.zero);
      expect(kinds(), ['open', 'leave']);
      expect(m.pending, isEmpty);
      expect((await SharedPreferences.getInstance()).getString('uc.v1.g.exam_monitor.q1'), isNull);
      m.cancel();
    });

    test('handed in while the network is down: the last leave is still retried a few times after stop', () {
      fakeAsync((async) {
        final m = reporter();
        m.start();
        async.flushMicrotasks();
        now = 2000;
        m.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        fail = const AppError.network();
        now = 9000;
        m.dispose(); // hand-in: the open leave is closed and queued, the first send fails
        async.flushMicrotasks();
        expect(m.pending.map((e) => e['kind']), ['leave']);
        fail = null;
        async.elapse(const Duration(seconds: 3));
        expect(m.pending, isEmpty);
        expect(kinds().last, 'leave');
      });
    });

    test('after stop the retries are bounded', () {
      fakeAsync((async) {
        var calls = 0;
        final m = ExamMonitorReporter(
          activityId: 'q1',
          userId: 's1',
          runNo: 1,
          deviceId: 'dev-a',
          device: (client: 'web', os: 'windows', browser: 'chrome'),
          clock: () => now,
          elapsed: () => 0,
          listen: false,
          send: (body) async {
            calls++;
            throw const AppError.network();
          },
        );
        m.start();
        async.flushMicrotasks();
        m.dispose();
        async.elapse(const Duration(minutes: 5));
        // start + its retry chain stopped by dispose, then examMonitorRetriesAfterStop more.
        final before = calls;
        async.elapse(const Duration(minutes: 5));
        expect(calls, before);
        expect(m.pending, isNotEmpty); // kept on the device for the next start
      });
    });

    List<Map<dynamic, dynamic>> signalEvents() => [
      for (final b in sent)
        for (final e in (b['events']! as List<Object?>).cast<Map<dynamic, dynamic>>())
          if (!const {'open', 'leave', 'away', 'beat'}.contains(e['kind'])) e,
    ];

    test('signals are folded: one event per kind (and clipboard action) per five minutes, at the first one', () {
      fakeAsync((async) {
        final m = reporter();
        m.start();
        async.flushMicrotasks();
        now = 2000;
        m.onSignal(MonitorSignal.paste);
        now = 3000;
        m.onSignal(MonitorSignal.paste);
        m.onSignal(MonitorSignal.copy);
        m.onSignal(MonitorSignal.screenshot);
        for (var i = 0; i < 1200; i++) {
          m.onSignal(MonitorSignal.paste);
        }
        async.elapse(const Duration(minutes: 4));
        expect(kinds(), ['open']); // nothing sent for signals yet
        async.elapse(const Duration(minutes: 1));
        expect(signalEvents(), [
          allOf(containsPair('kind', 'clipboard'), containsPair('action', 'paste'), containsPair('at', 2000), containsPair('count', 1000)),
          allOf(containsPair('kind', 'clipboard'), containsPair('action', 'copy'), containsPair('count', 1)),
          allOf(containsPair('kind', 'screenshot'), containsPair('count', 1)),
        ]);
        // One request for all of them.
        expect(sent.where((b) => (b['events']! as List<Object?>).any((e) => (e! as Map)['count'] != null)), hasLength(1));
        expect(signalEvents()[2].keys, isNot(contains('action')));
        // The next one opens a new five minutes; a hand-in sends it at once.
        now = 400000;
        m.onSignal(MonitorSignal.paste);
        m.dispose();
        async.flushMicrotasks();
        expect(signalEvents(), hasLength(4));
        expect(signalEvents().last, allOf(containsPair('action', 'paste'), containsPair('at', 400000), containsPair('count', 1)));
        final requests = sent.length;
        async.elapse(const Duration(minutes: 10));
        expect(sent, hasLength(requests));
      });
    });

    test('a leave in the meantime goes at once; the folded signals still wait for their five minutes', () {
      fakeAsync((async) {
        final m = reporter();
        m.start();
        async.flushMicrotasks();
        m.onSignal(MonitorSignal.copy);
        m.onLifecycle(AppLifecycleState.hidden);
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(kinds(), ['open', 'away', 'leave']);
        async.elapse(const Duration(minutes: 5));
        expect(kinds(), ['open', 'away', 'leave', 'clipboard']);
        m.cancel();
      });
    });

    test('folded signals survive a reload and go with the next start', () async {
      fail = const AppError.network();
      final m = reporter();
      await m.start();
      m.onSignal(MonitorSignal.multiWindow);
      m.onSignal(MonitorSignal.multiWindow);
      await Future<void>.delayed(Duration.zero);
      m.cancel();
      fail = null;
      final again = reporter();
      await again.start();
      expect(signalEvents().single, allOf(containsPair('kind', 'multi_window'), containsPair('count', 2)));
      again.cancel();
    });

    test('Web: a blurred window that stays visible is a blur signal, not a leave; hidden after it, a leave from the blur', () {
      fakeAsync((async) {
        final m = reporter();
        m.start();
        async.flushMicrotasks();
        now = 2000;
        m.onLifecycle(AppLifecycleState.inactive);
        now = 3000;
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(kinds(), ['open']); // no away, no leave
        now = 5000;
        m.onLifecycle(AppLifecycleState.inactive);
        now = 6000;
        m.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        now = 9000;
        m.onLifecycle(AppLifecycleState.inactive);
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        final leave = sent
            .expand((b) => b['events']! as List<Object?>)
            .cast<Map<dynamic, dynamic>>()
            .firstWhere((e) => e['kind'] == 'leave');
        expect(leave['left_at'], 5000);
        expect(leave['returned_at'], 9000);
        m.dispose();
        async.flushMicrotasks();
        expect(signalEvents().single, allOf(containsPair('kind', 'blur'), containsPair('count', 1), containsPair('at', 2000)));
      });
    });

    for (final os in ['macos', 'windows']) {
      test('the $os app: a window that lost the focus is a blur, a hidden one a leave', () {
        fakeAsync((async) {
          final m = ExamMonitorReporter(
            activityId: 'q1',
            userId: 's1',
            runNo: 1,
            deviceId: 'dev-a',
            device: (client: 'other', os: os, browser: null),
            clock: () => now,
            elapsed: () => 0,
            listen: false,
            send: (body) async => sent.add(body),
          );
          m.start();
          async.flushMicrotasks();
          expect(m.web, isFalse, reason: 'no browser checks');
          m.onLifecycle(AppLifecycleState.inactive);
          m.onLifecycle(AppLifecycleState.resumed);
          m.onLifecycle(AppLifecycleState.hidden);
          m.onLifecycle(AppLifecycleState.resumed);
          m.dispose();
          async.flushMicrotasks();
          expect(kinds(), ['open', 'away', 'leave', 'blur']);
        });
      });
    }

    test('the App: inactive (a notification shade, a system sheet) is nothing', () {
      fakeAsync((async) {
        final m = ExamMonitorReporter(
          activityId: 'q1',
          userId: 's1',
          runNo: 1,
          deviceId: 'dev-a',
          device: (client: 'android', os: 'android', browser: null),
          clock: () => now,
          elapsed: () => 0,
          listen: false,
          send: (body) async => sent.add(body),
        );
        m.start();
        async.flushMicrotasks();
        m.onLifecycle(AppLifecycleState.inactive);
        m.onLifecycle(AppLifecycleState.resumed);
        m.dispose();
        async.flushMicrotasks();
        expect(kinds(), ['open']);
      });
    });

    test('UniCou’s own picker: up to two minutes away (or blurred) is no leave, a longer one is a leave marked so (or a blur)', () {
      fakeAsync((async) {
        final m = reporter();
        m.start();
        async.flushMicrotasks();
        late Completer<void> picking;
        void openPicker() {
          picking = Completer<void>();
          unawaited(whileOwnPicker(() => picking.future));
        }

        // The file dialog blurs the window.
        openPicker();
        m.onLifecycle(AppLifecycleState.inactive);
        picking.complete();
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        // The camera hides the page: no away, and back within two minutes nothing at all.
        openPicker();
        now = 10000;
        m.onLifecycle(AppLifecycleState.hidden);
        async.flushMicrotasks();
        now = 10000 + ownPickerAllowance.inMilliseconds;
        m.onLifecycle(AppLifecycleState.resumed);
        picking.complete();
        async.flushMicrotasks();
        expect(kinds(), ['open']);
        // Longer: still a leave, from when it began, marked as begun in the picker.
        openPicker();
        now = 200000;
        m.onLifecycle(AppLifecycleState.hidden);
        now = 200000 + ownPickerAllowance.inMilliseconds + 1;
        m.onLifecycle(AppLifecycleState.resumed);
        picking.complete();
        async.flushMicrotasks();
        expect(kinds(), ['open', 'leave']);
        final leave = (sent.last['events']! as List<Object?>).single! as Map;
        expect(leave, allOf(containsPair('left_at', 200000), containsPair('picker', true)));
        // Without the picker the same leave is an ordinary one, with its away.
        now = 400000;
        m.onLifecycle(AppLifecycleState.hidden);
        m.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(kinds(), ['open', 'leave', 'away', 'leave']);
        expect((sent.last['events']! as List<Object?>).single! as Map, isNot(contains('picker')));
        expect(signalEvents(), isEmpty);
        // A file dialog left open longer than the allowance is a blur after all, from when it began.
        openPicker();
        now = 600000;
        m.onLifecycle(AppLifecycleState.inactive);
        now = 600000 + ownPickerAllowance.inMilliseconds + 1;
        m.onLifecycle(AppLifecycleState.resumed);
        picking.complete();
        m.dispose();
        async.flushMicrotasks();
        expect(signalEvents(), [
          allOf(containsPair('kind', 'picker'), containsPair('count', 2), containsPair('duration_ms', ownPickerAllowance.inMilliseconds)),
          allOf(containsPair('kind', 'blur'), containsPair('at', 600000)),
        ]);
      });
    });

    test('listens to the device’s signals while reporting, and no longer once stopped', () async {
      final signals = StreamController<MonitorSignal>.broadcast();
      final m = ExamMonitorReporter(
        activityId: 'q1',
        userId: 's1',
        runNo: 1,
        deviceId: 'dev-a',
        device: (client: 'ios', os: 'ios', browser: null),
        clock: () => now,
        elapsed: () => 0,
        listen: false,
        signals: signals.stream,
        send: (body) async => sent.add(body),
      );
      await m.start();
      signals.add(MonitorSignal.recording);
      await Future<void>.delayed(Duration.zero);
      m.dispose();
      signals.add(MonitorSignal.screenshot);
      await Future<void>.delayed(Duration.zero);
      expect(signalEvents().map((e) => e['kind']), ['recording']);
      await signals.close();
    });

    test('a killed App that left the paper finishes the leave on the next start', () async {
      SharedPreferences.setMockInitialValues({
        'uc.v1.g.exam_monitor.q1': jsonEncode({'user': 's1', 'run': 1, 'left_at': 500, 'events': <Object>[]}),
      });
      now = 7000;
      final m = reporter();
      await m.start();
      final events = (sent.single['events']! as List<Object?>).cast<Map<dynamic, dynamic>>();
      expect(events.map((e) => e['kind']), ['leave', 'open', 'beat']);
      expect(events.first['left_at'], 500);
      expect(events.first['returned_at'], 7000);
      m.dispose();
    });

    for (final code in ['exam.errMonitorClosed', 'exam.errMonitorOff']) {
      test('$code (409): the backlog is dropped and nothing more is reported', () async {
        fail = AppError(code: code, status: 409);
        final m = reporter();
        await m.start();
        expect(m.pending, isEmpty);
        fail = null;
        m.onLifecycle(AppLifecycleState.hidden);
        await Future<void>.delayed(Duration.zero);
        expect(sent, isEmpty);
        m.dispose();
      });
    }
  });

  test('live state: away signals and stored events (T-EXAM-09)', () {
    var s = reduceLive(const LiveState(), ev('monitor.away', {'activity_id': 'q1', 'user_id': 's1', 'display_name': '學生甲', 'away': true}));
    expect(s.monitor['q1']!.away, {'s1': '學生甲'});
    s = reduceLive(s, ev('monitor.event', {'activity_id': 'q1', 'event': eventJson('e1', duration: 8000, suspicious: true)}));
    final m = s.monitor['q1']!;
    expect(m.rev, 1);
    expect(m.away, isEmpty);
    expect(m.latest!.durationMs, 8000);
    expect(m.latest!.suspicious, isTrue);
  });

  Future<List<Map<String, dynamic>>> bootStudent(WidgetTester tester, {required bool monitor}) async {
    final bodies = <Map<String, dynamic>>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final items = [examItem('i1', withKey: false)];
    final api = await signedInApi({
      ...activityRoutes(role: 'student'),
      'GET /activities/q1': (o) async => json(
        examJson(
          student: true,
          items: items,
          endsAt: now + 600000,
          mySubmission: submissionJson(),
          exam: monitor ? monitoredExam : const {'shuffle_items': false, 'shuffle_options': false, 'multi_scoring': 'all_or_nothing'},
        ),
      ),
      'GET /activities/q1/my-response': (o) async => json(myResponse()),
      'POST /activities/q1/monitor-events': (o) async {
        bodies.add(bodyOf(o));
        return json({'stored': 1, 'suspicious_after_ms': 5000});
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1600));
    await connectLive(
      tester,
      api,
      activities: [liveActivity(kind: 'exam', endsAt: now + 600000, items: items)],
    );
    await tester.pumpAndSettle();
    return bodies;
  }

  testWidgets('proctored paper: the notice comes first; accepting shows the paper and starts reporting (T-EXAM-11)', (tester) async {
    final bodies = await bootStudent(tester, monitor: true);
    expect(find.byKey(const ValueKey('exam-monitor-gate')), findsOneWidget);
    expect(find.textContaining('裝置類型：僅記錄平台與瀏覽器種類'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-submit')), findsNothing); // the paper is not shown yet
    expect(bodies, isEmpty); // nothing reported before accepting

    await tester.tap(find.byKey(const ValueKey('exam-monitor-accept')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-gate')), findsNothing);
    expect(find.byKey(const ValueKey('exam-submit')), findsOneWidget);
    // In the bar beside the title, never in the paper; the details are behind its button.
    expect(
      find.descendant(of: find.byKey(const ValueKey('exam-answer-bar')), matching: find.byKey(const ValueKey('exam-protection'))),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('exam-protection-help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-protection-dialog')), findsOneWidget);
    expect(find.text('考試防護：標準'), findsOneWidget);
    expect(find.textContaining('裝置類型：僅記錄平台與瀏覽器種類'), findsOneWidget);
    await tester.tap(find.text('關閉'));
    await tester.pumpAndSettle();
    expect(bodies, isNotEmpty);
    expect(bodies.first['device_id'], isA<String>());
    expect(bodies.first.keys, containsAll(['client', 'os']));
    expect((bodies.first['events'] as List).map((e) => (e as Map)['kind']), ['open', 'beat']);
    // Remembered for this paper and run (a reload does not ask again).
    expect((await SharedPreferences.getInstance()).getString('uc.v1.g.exam_monitor_ack.q1'), 's1:1');
    // The last report goes out as the paper goes.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('proctoring off: no notice and nothing reported (T-EXAM-11)', (tester) async {
    final bodies = await bootStudent(tester, monitor: false);
    expect(find.byKey(const ValueKey('exam-monitor-gate')), findsNothing);
    expect(find.byKey(const ValueKey('exam-protection')), findsNothing);
    expect(find.byKey(const ValueKey('exam-submit')), findsOneWidget);
    expect(bodies, isEmpty);
  });

  testWidgets('dashboard: a class leaving and coming back for a minute is a read each 10 s, and one after the last', (tester) async {
    final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/monitor': (o) async => json(viewJson())});
    int reads() => api.calls('GET', '/activities/q1/monitor').length;
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: const Size(1280, 1600));
    await connectLive(tester, api);
    final opened = reads();
    for (var i = 0; i < 40; i++) {
      final data = {'activity_id': 'q1', 'user_id': 's2', 'display_name': '學生乙', 'away': i.isEven};
      api.live.last.push('monitor.away', seq: 2 + i, ts: 0, data: data);
      await tester.pump(const Duration(milliseconds: 1500));
    }
    expect(reads() - opened, inInclusiveRange(5, 7));
    await tester.pump(const Duration(seconds: 15));
    final settled = reads();
    await tester.pump(const Duration(seconds: 30));
    expect(reads(), settled);

    // The last event of a burst is always followed by a read.
    api.live.last.push(
      'monitor.event',
      seq: 50,
      ts: 0,
      data: {
        'activity_id': 'q1',
        'event': eventJson('e8', user: 's2'),
      },
    );
    await tester.pump(const Duration(seconds: 2));
    api.live.last.push(
      'monitor.event',
      seq: 51,
      ts: 0,
      data: {
        'activity_id': 'q1',
        'event': eventJson('e9', user: 's2'),
      },
    );
    await tester.pump(const Duration(seconds: 2));
    expect(reads(), settled + 1);
    await tester.pump(const Duration(seconds: 10));
    expect(reads(), settled + 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dashboard: counts, class states and device types, away now in red, only suspicious, alerts (T-EXAM-12)', (tester) async {
    var reads = 0;
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1/monitor': (o) async {
        reads++;
        return json(viewJson(s3AwaySince: reads == 1 ? 1 : null));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: const Size(1280, 1600));
    await connectLive(tester, api);
    expect(find.text('作答監控'), findsWidgets);
    expect(find.textContaining('超過 5 秒記為可疑'), findsOneWidget);
    String stat(String k) => tester.widget<Text>(find.byKey(ValueKey('exam-monitor-stat-$k-n'))).data!;
    expect([stat('roster'), stat('not-entered'), stat('entered'), stat('suspicious'), stat('submitted')], ['3', '1', '2', '2', '1']);

    // Class: state, device types, and s3 away (from the server's state when the page opened).
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-monitor-student-s1-state'))).data, '已交卷');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-monitor-student-s1-device'))).data, 'Web · Windows · Chrome、iOS App');
    expect(tester.widget<Text>(find.byKey(const ValueKey('exam-monitor-student-s2-device'))).data, 'Android App');
    expect(find.byKey(const ValueKey('exam-monitor-student-s3-away-now')), findsOneWidget);
    expect(find.text('離開作答畫面'), findsOneWidget);

    // Live: s2 leaves now (red marker); the page re-reads.
    api.live.last.push('monitor.away', seq: 2, ts: 0, data: {'activity_id': 'q1', 'user_id': 's2', 'display_name': '學生乙', 'away': true});
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    // The red marker is live; the re-read waits for the 1 s debounce (SDD §22.32.5).
    expect(find.byKey(const ValueKey('exam-monitor-student-s2-away-now')), findsOneWidget);
    expect(reads, 1);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.byKey(const ValueKey('exam-monitor-student-s2-away-now')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-student-s3-away-now')), findsNothing); // s3 came back meanwhile
    // Back: the stored event clears it.
    api.live.last.push(
      'monitor.event',
      seq: 3,
      ts: 0,
      data: {
        'activity_id': 'q1',
        'event': eventJson('e4', user: 's2'),
      },
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-student-s2-away-now')), findsNothing);

    // Sorting: most suspicious first; then by leaves (two taps → most first).
    double y(String uid) => tester.getTopLeft(find.byKey(ValueKey('exam-monitor-student-$uid-away'))).dy;
    expect(y('s1'), lessThan(y('s2')));
    await tester.tap(find.text('離開次數'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('離開次數'));
    await tester.pumpAndSettle();
    expect(y('s2'), lessThan(y('s1')));

    // Only suspicious: s1 (2 suspicious, two devices) stays.
    await tester.tap(find.byKey(const ValueKey('exam-monitor-only-suspicious')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-student-s1-state')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-student-s3-state')), findsNothing);

    // Alerts: time and detail.
    await tester.tap(find.byKey(const ValueKey('exam-monitor-tab-feed')));
    await tester.pumpAndSettle();
    expect(find.textContaining('離開作答畫面 8 秒 · 裝置時間 10:00:00–10:00:08'), findsOneWidget);
    expect(find.textContaining('在第 2 台裝置開啟考卷'), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-flag-e2')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-flag-e3')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-flag-e1')), findsNothing);
  });

  testWidgets('dashboard on a phone: one card per student', (tester) async {
    final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/monitor': (o) async => json(viewJson())});
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: const Size(390, 1600));
    await connectLive(tester, api);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-students')), findsNothing); // no table
    expect(find.byKey(const ValueKey('exam-monitor-student-s1')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-sort')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('proctoring off: the dashboard says so', (tester) async {
    final api = await signedInApi({...activityRoutes(), 'GET /activities/q1/monitor': (o) async => json(viewJson(enabled: false))});
    await bootApp(tester, api, location: '/courses/c1/activities/q1/monitor', settle: false, size: const Size(1280, 1600));
    await connectLive(tester, api);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-disabled')), findsOneWidget);
  });

  testWidgets('after the exam closed the log stays readable from exam statistics, only when proctoring was on', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed', exam: monitoredExam)),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
      'GET /activities/q1/monitor': (o) async => json(viewJson(status: 'closed', events: const [])),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 1600));
    await tester.tap(find.byKey(const ValueKey('exam-stats-monitor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-monitor-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('exam-monitor-tag-away')), findsNothing); // closed: nobody "away"
    await tester.tap(find.byKey(const ValueKey('exam-monitor-tab-feed')));
    await tester.pumpAndSettle();
    expect(find.text('目前尚無離開作答畫面或多裝置開啟的紀錄'), findsOneWidget);
  });

  testWidgets('exam statistics of an exam without proctoring: no entry', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'GET /activities/q1': (o) async => json(examJson(status: 'closed')),
      'GET /activities/q1/exam-stats': (o) async => json(examStatsJson()),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1/exam-stats', size: const Size(1280, 1600));
    expect(find.byKey(const ValueKey('exam-stats-monitor')), findsNothing);
  });
}
