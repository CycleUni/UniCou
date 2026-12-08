import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show listEquals;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_state.dart';
import '../../core/l10n/locale.dart';
import '../../core/notifications/local_notifier.dart';
import '../../core/routing/router.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart';
import 'personal_timetable.dart';
import 'timetable_page.dart' show TimetableEntry, timetableEntries;

/// Lead times offered (minutes before the class starts); [ClassReminderSettings.defaults] uses 10.
const reminderLeadChoices = [5, 10, 15, 30];

/// Local notification ids of class reminders: [reminderIdBase] … [reminderIdBase] + [reminderMax] − 1. iOS keeps
/// at most 64 pending local notifications per app, so a week holds at most [reminderMax] reminders.
const reminderIdBase = 7100;
const reminderMax = 60;

/// 上課前提醒 (C-FBK-02, SDD §22.29): per device, off by default, 10 minutes before when turned on.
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

/// Where the settings are kept (shared_preferences, this device only). Overridable in tests.
abstract class ClassReminderStore {
  Future<ClassReminderSettings?> load();
  Future<void> save(ClassReminderSettings s);
}

class SharedPrefsClassReminderStore implements ClassReminderStore {
  static const key = 'uc_class_reminders';

  @override
  Future<ClassReminderSettings?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      return raw == null ? null : ClassReminderSettings.fromJson(jsonDecode(raw));
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(ClassReminderSettings s) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, jsonEncode(s.toJson()));
    } on Object {
      // Not persisted: the choice still applies for this run.
    }
  }
}

class MemoryClassReminderStore implements ClassReminderStore {
  MemoryClassReminderStore([this.value]);
  ClassReminderSettings? value;
  @override
  Future<ClassReminderSettings?> load() async => value;
  @override
  Future<void> save(ClassReminderSettings s) async => value = s;
}

final classReminderStoreProvider = Provider<ClassReminderStore>((ref) => SharedPrefsClassReminderStore());

final classReminderSettingsProvider = NotifierProvider<ClassReminderSettingsController, ClassReminderSettings>(
  ClassReminderSettingsController.new,
);

class ClassReminderSettingsController extends Notifier<ClassReminderSettings> {
  bool _changed = false;
  Future<void> _loading = Future.value();

  /// Completes once the saved settings have been read (the state before that is only the default).
  Future<void> get loaded => _loading;

  @override
  ClassReminderSettings build() {
    _loading = _load();
    return ClassReminderSettings.defaults;
  }

  Future<void> _load() async {
    final saved = await ref.read(classReminderStoreProvider).load();
    if (saved != null && !_changed && ref.mounted) state = saved;
  }

  Future<void> set(ClassReminderSettings s) async {
    _changed = true;
    state = s;
    await ref.read(classReminderStoreProvider).save(s);
  }
}

int? _minutesOf(String hhmm) {
  final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(hhmm);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

/// Weekly reminders of [entries] (course meetings and hand-added classes), [lead] minutes before each start
/// (Asia/Taipei), sorted by time, at most [reminderMax]. Entries without a start time are skipped; a reminder
/// before midnight moves to the previous weekday.
List<WeeklyNotification> planClassReminders(List<TimetableEntry> entries, int lead, AppLocalizations l10n) {
  final seen = <String>{};
  final out = <({int weekday, int minute, TimetableEntry e, String start})>[];
  for (final e in entries) {
    final start = _minutesOf(e.meeting.startTime);
    if (start == null) continue;
    if (!seen.add('${e.course.id}|${e.meeting.weekday}|$start')) continue;
    var minute = start - lead;
    var weekday = e.meeting.weekday;
    if (minute < 0) {
      minute += 24 * 60;
      weekday = (weekday + 6) % 7;
    }
    out.add((weekday: weekday, minute: minute, e: e, start: e.meeting.startTime));
  }
  out.sort((a, b) {
    final d = a.weekday.compareTo(b.weekday);
    return d != 0 ? d : a.minute.compareTo(b.minute);
  });
  return [
    for (final (i, r) in out.take(reminderMax).indexed)
      WeeklyNotification(
        id: reminderIdBase + i,
        weekday: r.weekday,
        minuteOfDay: r.minute,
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
  final locale = ref.watch(languageProvider).locale ?? resolveLocale(PlatformDispatcher.instance.locales);
  final courses = await ref.watch(coursesProvider.future);
  List<PersonalEntry> personal;
  try {
    personal = await ref.watch(personalTimetableProvider.future);
  } on Object {
    personal = const []; // Their failure never drops the courses' reminders.
  }
  return planClassReminders(timetableEntries(courses, personal), settings.leadMinutes, lookupAppLocalizations(locale));
});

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
    _taps = _local.onTap.listen(_open);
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

  Future<void> _apply(List<WeeklyNotification> plan) async {
    if (_disposed || listEquals(plan, _applied)) return;
    final l10n = lookupAppLocalizations(_ref.read(languageProvider).locale ?? resolveLocale(PlatformDispatcher.instance.locales));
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
    unawaited(_taps?.cancel());
  }
}

/// 上課前提醒 in 通知 settings (C-FBK-02): on/off and the lead time; this device only. Turning it on asks for
/// notification permission and stays off when refused. The web has no local notifications: a note says so.
class ClassReminderSettingsSection extends ConsumerStatefulWidget {
  const ClassReminderSettingsSection({super.key});

  @override
  ConsumerState<ClassReminderSettingsSection> createState() => _ClassReminderSettingsSectionState();
}

class _ClassReminderSettingsSectionState extends ConsumerState<ClassReminderSettingsSection> {
  bool _asking = false;

  Future<void> _toggle(bool on) async {
    final ctl = ref.read(classReminderSettingsProvider.notifier);
    final current = ref.read(classReminderSettingsProvider);
    if (!on) return ctl.set(current.copyWith(enabled: false));
    setState(() => _asking = true);
    final allowed = await ref.read(localNotifierProvider).requestPermission();
    if (!mounted) return;
    setState(() => _asking = false);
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
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          )
        else ...[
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
