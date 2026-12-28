import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/l10n/locale.dart';
import '../../core/l10n/locale_sync.dart';
import '../../core/network/api_client.dart' show noRetry;
import '../../core/notifications/local_notifier.dart';
import '../../core/push/push_service.dart';
import '../../core/routing/router.dart';
import '../../core/routing/routes.dart';
import '../../core/storage/local_store.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart';
import 'own_week.dart';
import 'personal_timetable.dart';
import 'timetable_page.dart' show TimetableEntry, timetableEntries;

/// Lead times offered (minutes before the class starts); [ClassReminderSettings.defaults] uses 10.
const reminderLeadChoices = [5, 10, 15, 30];

/// Local notification ids of class reminders: [reminderIdBase] … [reminderIdBase] + [reminderMax] − 1. iOS keeps
/// at most 64 pending local notifications per app, so a week holds at most [reminderMax] reminders.
const reminderIdBase = 7100;
const reminderMax = 60;

/// Class reminders (C-FBK-02, SDD §22.29): per account on each device, off by default, 10 minutes before when turned on.
class ClassReminderSettings {
  const ClassReminderSettings({this.enabled = false, this.leadMinutes = 10});

  static const defaults = ClassReminderSettings();

  final bool enabled;
  final int leadMinutes;

  ClassReminderSettings copyWith({bool? enabled, int? leadMinutes}) =>
      ClassReminderSettings(enabled: enabled ?? this.enabled, leadMinutes: leadMinutes ?? this.leadMinutes);

  Map<String, Object> toJson() => {'enabled': enabled, 'lead': leadMinutes};

  static ClassReminderSettings fromJson(Object? j) {
    if (j is! Map) return defaults;
    final lead = j['lead'];
    return ClassReminderSettings(
      enabled: j['enabled'] == true,
      leadMinutes: lead is int && reminderLeadChoices.contains(lead) ? lead : defaults.leadMinutes,
    );
  }

  @override
  bool operator ==(Object other) => other is ClassReminderSettings && other.enabled == enabled && other.leadMinutes == leadMinutes;

  @override
  int get hashCode => Object.hash(enabled, leadMinutes);
}

/// Where the settings are kept: shared_preferences on this device, one entry per account, so on a shared device
/// B never inherits A's reminders and signing out leaves every account's choice as it was. The setting kept per
/// device by earlier versions goes to the account signed in when the app is updated and is then removed; if no
/// one is signed in at that point it is dropped, so the next person to sign in on a shared device never gets it.
/// Overridable in tests.
abstract class ClassReminderStore {
  Future<ClassReminderSettings?> load(String userId);
  Future<void> save(String userId, ClassReminderSettings s);

  /// Drops the per-device setting of earlier versions (nobody was signed in to take it).
  Future<void> discardLegacy();
}

class SharedPrefsClassReminderStore implements ClassReminderStore {
  /// The per-device entry of earlier versions (migrated, then removed).
  static const legacyKey = 'uc_class_reminders';

  static StoreKey keyOf(String userId) => StoreKey.user(userId, 'class_reminders', legacy: ['$legacyKey:$userId']);

  @override
  Future<ClassReminderSettings?> load(String userId) async {
    try {
      const store = LocalStore();
      final raw = await store.getString(keyOf(userId));
      if (raw != null) return ClassReminderSettings.fromJson(jsonDecode(raw));
      final legacy = await store.readLegacy(legacyKey);
      if (legacy == null) return null;
      await store.setString(keyOf(userId), legacy);
      await store.dropLegacy(legacyKey);
      return ClassReminderSettings.fromJson(jsonDecode(legacy));
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(String userId, ClassReminderSettings s) async {
    try {
      await const LocalStore().setString(keyOf(userId), jsonEncode(s.toJson()));
    } on Object {
      // Not persisted: the choice still applies for this run.
    }
  }

  @override
  Future<void> discardLegacy() async {
    try {
      await const LocalStore().dropLegacy(legacyKey);
    } on Object {
      // Tried again the next time the app starts signed out.
    }
  }
}

/// In memory, for tests: [legacy] plays the per-device setting of earlier versions.
class MemoryClassReminderStore implements ClassReminderStore {
  MemoryClassReminderStore([this.legacy, Map<String, ClassReminderSettings>? byUser]) : byUser = {...?byUser};

  ClassReminderSettings? legacy;
  final Map<String, ClassReminderSettings> byUser;

  @override
  Future<ClassReminderSettings?> load(String userId) async {
    final own = byUser[userId];
    if (own != null) return own;
    final l = legacy;
    if (l == null) return null;
    legacy = null;
    return byUser[userId] = l;
  }

  @override
  Future<void> save(String userId, ClassReminderSettings s) async => byUser[userId] = s;

  @override
  Future<void> discardLegacy() async => legacy = null;
}

final classReminderStoreProvider = Provider<ClassReminderStore>((ref) => SharedPrefsClassReminderStore());

/// The signed-in account's reminder settings (defaults while signed out or before they are read). Rebuilt when
/// another account signs in, so each account sees and changes only its own.
final classReminderSettingsProvider = NotifierProvider<ClassReminderSettingsController, ClassReminderSettings>(
  ClassReminderSettingsController.new,
);

class ClassReminderSettingsController extends Notifier<ClassReminderSettings> {
  String? _userId;
  bool _changed = false;
  Future<void> _loading = Future.value();

  /// Completes once the saved settings have been read (the state before that is only the default).
  Future<void> get loaded => _loading;

  @override
  ClassReminderSettings build() {
    final auth = ref.watch(authStateProvider.select((a) => (signedOut: a is SignedOut, userId: a is SignedIn ? a.userId : null)));
    final userId = auth.userId;
    // Signed out for sure (not still restoring): nobody is here to take the old per-device setting.
    if (auth.signedOut) unawaited(ref.read(classReminderStoreProvider).discardLegacy());
    _userId = userId;
    _changed = false;
    _loading = userId == null ? Future.value() : _load(userId);
    return ClassReminderSettings.defaults;
  }

  Future<void> _load(String userId) async {
    final saved = await ref.read(classReminderStoreProvider).load(userId);
    if (saved != null && !_changed && ref.mounted && _userId == userId) state = saved;
  }

  /// Applies [s] and saves it for the signed-in account (signed out: applies for this run only).
  Future<void> set(ClassReminderSettings s) async {
    _changed = true;
    state = s;
    final userId = _userId;
    if (userId != null) await ref.read(classReminderStoreProvider).save(userId, s);
  }
}

int? _minutesOf(String hhmm) {
  final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(hhmm);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

/// Weekly reminders of [entries] (course meetings and hand-added classes, on their own clocks), [lead] minutes before each start,
/// sorted by when they come, at most [reminderMax]. Entries without a start time are skipped; a reminder before midnight moves
/// to the previous weekday. The words say the time on the device's clock.
///
/// A course's repeats on the clock of the course, so a change to daylight saving time needs no new plan. A hand-added class is on
/// the device's clock, whose zone has no name here: on a device that is not at Taiwan's time it repeats in UTC, as of [nowMs].
List<WeeklyNotification> planClassReminders(List<TimetableEntry> entries, int lead, AppLocalizations l10n, int nowMs) {
  const week = 7 * 24 * 60;
  final offset = deviceUtcOffset(nowMs).inMinutes;
  final elsewhere = CourseZone.of(null).differs(nowMs);
  final seen = <String>{};
  final out = <({int at, int own, String timeZone, TimetableEntry e, String start})>[];
  for (final e in entries) {
    final start = _minutesOf(e.meeting.startTime);
    if (start == null) continue;
    if (!seen.add('${e.course.id}|${e.meeting.weekday}|$start')) continue;
    final at = (e.meeting.weekday * 24 * 60 + start - lead) % week;
    if (e.personal != null) {
      out.add((
        at: elsewhere ? (at - offset) % week : at,
        own: at,
        timeZone: elsewhere ? 'UTC' : CourseZone.of(null).name,
        e: e,
        start: e.meeting.startTime,
      ));
    } else {
      final own = ownMeetings(e.meeting, e.course.region, nowMs).first.meeting;
      out.add((
        at: at,
        own: (own.weekday * 24 * 60 + own.startMinute - lead) % week,
        timeZone: CourseZone.of(e.course.region).name,
        e: e,
        start: own.startTime,
      ));
    }
  }
  out.sort((a, b) => a.own.compareTo(b.own));
  return [
    for (final (i, r) in out.take(reminderMax).indexed)
      WeeklyNotification(
        id: reminderIdBase + i,
        weekday: r.at ~/ (24 * 60),
        minuteOfDay: r.at % (24 * 60),
        timeZone: r.timeZone,
        title: r.e.course.title,
        body: (r.e.meeting.location ?? '').trim().isEmpty
            ? l10n.reminderBody(lead, r.start)
            : l10n.reminderBodyAt(lead, r.start, r.e.meeting.location!.trim()),
        route: r.e.personal != null ? Routes.timetable : Routes.course(r.e.course.id),
      ),
  ];
}

/// The reminders the device should hold now: none when signed out, turned off, or unsupported (web).
/// Recomputed when the settings, the account, the courses (GET /courses) or the hand-added classes change.
/// Stays loading (the device keeps what it has) while the session is still being restored or the saved settings
/// are being read, so a cold start — offline included — never cancels the reminders it cannot yet recompute.
final classReminderPlanProvider = FutureProvider<List<WeeklyNotification>>((ref) async {
  final auth = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : (a is AuthUnknown ? '' : null)));
  ref.watch(classReminderSettingsProvider);
  if (!ref.watch(localNotifierProvider).supported) return const [];
  if (auth == '') return Completer<List<WeeklyNotification>>().future; // rebuilt when the session is known
  final userId = auth;
  if (userId == null) return const [];
  await ref.read(classReminderSettingsProvider.notifier).loaded;
  final settings = ref.read(classReminderSettingsProvider);
  if (!settings.enabled) return const [];
  final locale = ref.watch(languageProvider).locale ?? resolveLocale(ref.watch(deviceLocalesProvider));
  final courses = await ref.watch(coursesProvider.future);
  List<PersonalEntry> personal;
  try {
    personal = await ref.watch(personalTimetableProvider.future);
  } on Object {
    personal = const []; // Their failure never drops the courses' reminders.
  }
  // SDD §22.62: no reminders for a course of a term that has not begun (the plan is made again on every start).
  final nowMs = ref.read(clockProvider)().millisecondsSinceEpoch;
  final onWeek = [
    for (final c in courses)
      if (c.onTimetable(nowMs)) c,
  ];
  return planClassReminders(timetableEntries(onWeek, personal), settings.leadMinutes, lookupAppLocalizations(locale), nowMs);
  // Made of other providers' reads: it follows them, and has nothing of its own to ask again.
}, retry: noRetry);

/// Only in-app pages a reminder may open.
String? reminderRoute(String? r) {
  if (r == null || r.contains('//') || r.contains('..') || r.contains('\\')) return null;
  return r == Routes.timetable || r.startsWith('/courses/') ? r : null;
}

/// Keeps the device's scheduled class reminders in step with [classReminderPlanProvider] (C-FBK-02): cancels
/// the previous set and schedules the new one whenever it changes, including sign-in / sign-out. A tapped
/// reminder opens its course (or the timetable). Watched by the root widget.
final classRemindersProvider = Provider<ClassReminderService>((ref) {
  final s = ClassReminderService(ref);
  ref.onDispose(s.dispose);
  unawaited(s.start());
  return s;
});

class ClassReminderService {
  ClassReminderService(this._ref);

  final Ref _ref;
  StreamSubscription<String>? _taps;
  bool _disposed = false;
  AppLifecycleListener? _lifecycle;

  /// The device's offset the plan was made with.
  Duration? _offset;

  /// A tapped reminder that launched the app before the session was restored.
  String? _pendingRoute;
  List<WeeklyNotification>? _applied;
  Future<void> _queue = Future.value();

  LocalNotifier get _local => _ref.read(localNotifierProvider);

  /// What was last scheduled (tests, diagnostics).
  List<WeeklyNotification>? get applied => _applied;

  Future<void> start() async {
    if (!_local.supported) return;
    await _local.init();
    if (_disposed) return;
    _offset = _offsetNow();
    _lifecycle = AppLifecycleListener(onResume: _planForOffset);
    _taps = _local.onTap.listen(_open);
    // Android channels (course notifications for pushes, class reminders) exist from the first start, named in the app's language.
    _ref.listen<LanguagePref>(languageProvider, (_, _) => unawaited(_ensureChannels()));
    _ref.listen<List<Locale>>(deviceLocalesProvider, (_, _) => unawaited(_ensureChannels()));
    unawaited(_ensureChannels());
    _ref.listen<AuthState>(authStateProvider, (prev, next) {
      if (prev is AuthUnknown && next is! AuthUnknown) _flushPending();
    });
    _ref.listen<AsyncValue<List<WeeklyNotification>>>(classReminderPlanProvider, (_, next) {
      final plan = next.value;
      // Loading keeps the previous set; an error (offline) too, so reminders survive a failed refresh.
      if (next.isLoading || next.hasError || plan == null) return;
      _queue = _queue.then((_) => _apply(plan));
    }, fireImmediately: true);
    final launched = await _local.launchRoute();
    if (launched != null && !_disposed) _open(launched);
  }

  Duration _offsetNow() => deviceUtcOffset(_ref.read(clockProvider)().millisecondsSinceEpoch);

  /// The device came to another zone, or its clock changed for daylight saving time: the plan is made again.
  void _planForOffset() {
    if (_disposed || _offset == _offsetNow()) return;
    _offset = _offsetNow();
    _ref.invalidate(classReminderPlanProvider);
  }

  Future<void> _ensureChannels() async {
    if (_disposed) return;
    final l10n = lookupAppLocalizations(_ref.read(languageProvider).locale ?? resolveLocale(_ref.read(deviceLocalesProvider)));
    await _local.ensureChannels(notificationChannels(l10n));
  }

  Future<void> _apply(List<WeeklyNotification> plan) async {
    if (_disposed || listEquals(plan, _applied)) return;
    final l10n = lookupAppLocalizations(_ref.read(languageProvider).locale ?? resolveLocale(_ref.read(deviceLocalesProvider)));
    try {
      for (final id in await _local.pendingIds()) {
        if (id >= reminderIdBase && id < reminderIdBase + reminderMax) await _local.cancel(id);
      }
      for (final n in plan) {
        await _local.scheduleWeekly(n, channelName: l10n.reminderChannelName, channelDescription: l10n.reminderChannelDescription);
      }
      _applied = plan;
    } on Object catch (e) {
      debugPrint('class reminders not scheduled ($e)');
    }
  }

  void _open(String route) {
    final r = reminderRoute(route);
    if (r == null || _disposed) return;
    final auth = _ref.read(authStateProvider);
    if (auth is AuthUnknown) {
      _pendingRoute = r; // cold start from a tap: opened once the session is restored
      return;
    }
    if (auth is SignedIn) _ref.read(routerProvider).go(r);
  }

  void _flushPending() {
    final r = _pendingRoute;
    _pendingRoute = null;
    if (r == null) return;
    // After the router has handled the auth change (splash → home / login), so ours wins.
    Future<void>.delayed(Duration.zero, () {
      if (!_disposed && _ref.read(authStateProvider) is SignedIn) _ref.read(routerProvider).go(r);
    });
  }

  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    unawaited(_taps?.cancel());
  }
}

/// Class reminders in notification settings (C-FBK-02): on/off and the lead time, for the signed-in account on this device.
/// Turning it on asks for notification permission and stays off when refused. When notifications were later turned
/// off in the system settings while reminders (or pushes) are still on here, a note says nothing will arrive and
/// offers the system settings; checked again whenever the app comes back to the foreground. The web has no local
/// notifications: a note says so.
class ClassReminderSettingsSection extends ConsumerStatefulWidget {
  const ClassReminderSettingsSection({super.key});

  @override
  ConsumerState<ClassReminderSettingsSection> createState() => _ClassReminderSettingsSectionState();
}

class _ClassReminderSettingsSectionState extends ConsumerState<ClassReminderSettingsSection> {
  bool _asking = false;

  /// Whether the OS lets UniCou show notifications (null: unknown, or not checked yet).
  bool? _osAllows;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_checkPermission()));
    unawaited(_checkPermission());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _checkPermission() async {
    final local = ref.read(localNotifierProvider);
    if (!local.supported) return;
    final allows = await local.notificationsEnabled();
    if (mounted && allows != _osAllows) setState(() => _osAllows = allows);
  }

  /// Something here is on that needs notifications: class reminders, or pushes the account has not turned off.
  bool _wantsNotifications(ClassReminderSettings s) {
    if (s.enabled) return true;
    final auth = ref.watch(authStateProvider);
    if (auth is! SignedIn || !ref.read(pushServiceProvider).available) return false;
    return NotifyPrefs.keys.any((k) => auth.notifyPrefs[k]);
  }

  Future<void> _toggle(bool on) async {
    final ctl = ref.read(classReminderSettingsProvider.notifier);
    final current = ref.read(classReminderSettingsProvider);
    if (!on) return ctl.set(current.copyWith(enabled: false));
    setState(() => _asking = true);
    final allowed = await ref.read(localNotifierProvider).requestPermission();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _osAllows = allowed ? true : _osAllows;
    });
    if (!allowed) {
      showToast(context, AppLocalizations.of(context).reminderPermissionDenied);
      return;
    }
    await ctl.set(current.copyWith(enabled: true));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = context.appColors.muted;
    final s = ref.watch(classReminderSettingsProvider);
    final supported = ref.watch(localNotifierProvider).supported;
    return Column(
      key: const ValueKey('class-reminders'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(l10n.reminderTitle, style: theme.textTheme.titleSmall),
        ),
        if (!supported)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              l10n.reminderUnsupported,
              key: const ValueKey('reminder-unsupported'),
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          )
        else ...[
          if (_osAllows == false && _wantsNotifications(s))
            Padding(
              key: const ValueKey('notify-permission-off'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.notifyPermissionOff, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
                  const SizedBox(height: 8),
                  UButton.secondary(
                    key: const ValueKey('notify-open-settings'),
                    compact: true,
                    onPressed: () => unawaited(ref.read(localNotifierProvider).openNotificationSettings()),
                    label: Text(l10n.notifyOpenSettings),
                  ),
                ],
              ),
            ),
          USwitchRow(
            key: const ValueKey('reminder-enabled'),
            title: Text(l10n.reminderSwitch),
            subtitle: Text(l10n.reminderHelp),
            value: s.enabled,
            onChanged: _asking ? null : _toggle,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: USegmented<int>(
              key: const ValueKey('reminder-lead'),
              expand: true,
              segments: [
                for (final m in reminderLeadChoices)
                  USegment(key: ValueKey('reminder-lead-$m'), value: m, label: l10n.reminderLead(m), enabled: s.enabled),
              ],
              selected: s.leadMinutes,
              onChanged: s.enabled ? (m) => ref.read(classReminderSettingsProvider.notifier).set(s.copyWith(leadMinutes: m)) : null,
            ),
          ),
        ],
      ],
    );
  }
}
