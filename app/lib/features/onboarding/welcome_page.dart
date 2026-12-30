import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/push/push_messaging.dart';
import '../../core/push/push_service.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/fill_scrollable.dart';
import '../auth/teacher_application.dart';

/// First sign-in of a new student account (SDD §22.33): a full-screen page over Home, shown once. It is opened from
/// Home, so a link followed at first sign-in opens as it always does, and one that arrives later opens above it.
Future<void> showWelcome(BuildContext context, WidgetRef ref) async {
  final me = ref.read(authStateProvider);
  if (me is! SignedIn || !me.welcome || me.examSession != null) return;
  // Read before the await: a sign-out while the page is open disposes Home (and this ref).
  final session = ref.read(sessionProvider);
  await Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      fullscreenDialog: true,
      pageBuilder: (_, _, _) => WelcomePage(me: me),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ),
  );
  session.finishWelcome();
}

enum _Step { about, notifications, role }

enum WelcomeRole { student, teacher }

/// What the page does where nobody has signed in, which is only the demo (lib/demo/demo_welcome.dart): no notifications
/// step, either role starts at once, and the chosen role lists [features] to start on.
class WelcomeTrial {
  const WelcomeTrial({required this.note, required this.featuresTitle, required this.features, required this.start});

  /// Under the first step's button.
  final String note;
  final String featuresTitle;
  final List<WelcomeFeature> Function(WelcomeRole role) features;

  /// Ends the page: on [path], or on Home without one.
  final void Function(WelcomeRole role, {String? path}) start;
}

typedef WelcomeFeature = ({IconData icon, String title, String body, String path});

/// Three steps: what UniCou is, notifications, student or teacher. Back goes one step back; it never leaves the page,
/// which only finishing does.
class WelcomePage extends ConsumerStatefulWidget {
  const WelcomePage({super.key, required SignedIn this.me}) : trial = null;

  const WelcomePage.trial(WelcomeTrial this.trial, {super.key}) : me = null;

  /// The new account; null in a [trial].
  final SignedIn? me;
  final WelcomeTrial? trial;

  /// The column's width on wide windows.
  static const maxWidth = 480.0;

  /// How long the first step waits for push to start before it goes on without the notification step.
  static const pushTimeout = Duration(seconds: 3);

  @override
  ConsumerState<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends ConsumerState<WelcomePage> {
  _Step _step = _Step.about;

  /// What the device says about notifications, null when push is not available; [_pushKnown] once it has said.
  PushPermission? _permission;
  bool _pushKnown = false;

  WelcomeRole? _role;
  bool _ticked = false;
  bool _busy = false;
  Object? _error;

  List<_Step> get _steps => [
    _Step.about,
    if (_permission != null && _permission != PushPermission.granted) _Step.notifications,
    _Step.role,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.trial == null) {
      unawaited(_readPush());
    } else {
      _pushKnown = true;
    }
  }

  Future<void> _readPush() async {
    PushPermission? permission;
    try {
      permission = await ref.read(pushServiceProvider).promptState().timeout(WelcomePage.pushTimeout);
    } on Object {
      // Unreadable, or push does not start (offline): as if this device had none. Nobody waits on this page for it.
    }
    if (!mounted) return;
    setState(() {
      _permission = permission;
      _pushKnown = true;
    });
  }

  void _go(_Step step) => setState(() => _step = step);

  void _next() => _go(_steps[_steps.indexOf(_step) + 1]);

  void _back() {
    final at = _steps.indexOf(_step);
    if (!_busy && at > 0) _go(_steps[at - 1]);
  }

  Future<void> _turnOn() async {
    final push = ref.read(pushServiceProvider);
    setState(() => _busy = true);
    var permission = _permission;
    try {
      // Nothing awaited before this: a browser only asks inside the click.
      await push.enable();
      permission = await push.promptState();
    } on Object {
      // Going on is right whatever happened; the account page still offers it.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _permission = permission;
      // Allowed now: the step drops out, so back does not return to it.
      _step = _Step.role;
    });
  }

  /// "Not now", or on from a step the system has already answered: no prompt of the app's own after this page.
  void _later() {
    ref.read(pushServiceProvider).declinePrompt(widget.me!.userId);
    _next();
  }

  /// Ends the page. A link may have opened another page above it meanwhile: only this one goes.
  void _close() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  Future<void> _becomeTeacher() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirmBecomeTeacher(context) || !mounted || _busy) return;
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final approved = await ref.read(sessionProvider).applyForTeacher(schoolId: widget.me!.school?.id);
      toast.show(approved ? l10n.teacherApplyApproved : l10n.teacherApplySubmitted);
      if (mounted) _close();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final steps = _steps;
    final number = steps.indexOf(_step) + 1;
    final gutter = MediaQuery.sizeOf(context).width < 360 ? 16.0 : 24.0;
    final content = _column(
      Padding(
        padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: switch (_step) {
            _Step.about => _about(l10n),
            _Step.notifications => _notifications(l10n),
            _Step.role => _roles(l10n),
          },
        ),
      ),
    );
    return PopScope(
      // System back: one step back, and nothing on the first.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Focus(
          autofocus: true,
          child: UPage(
            key: const ValueKey('welcome-page'),
            documentTitle: l10n.welcomeTitle,
            showTitle: false,
            largeTitle: false,
            automaticallyImplyLeading: false,
            body: SafeArea(
              child: Column(
                children: [
                  _column(
                    SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          const SizedBox(width: 4),
                          SizedBox(
                            width: 48,
                            child: number > 1 ? UBackButton(key: const ValueKey('welcome-back'), onPressed: _busy ? null : _back) : null,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: UProgressBar(value: number / steps.length, semanticLabel: l10n.welcomeProgress(number, steps.length)),
                          ),
                          const SizedBox(width: 60),
                        ],
                      ),
                    ),
                  ),
                  // A new step starts at its top.
                  Expanded(
                    child: widget.trial != null && _step == _Step.role
                        // At the top from the start: the features that follow a choice do not move the cards.
                        ? SingleChildScrollView(key: ValueKey(_step), child: content)
                        : FillScrollable(key: ValueKey(_step), child: content),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _column(Widget child) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: WelcomePage.maxWidth),
      child: child,
    ),
  );

  Widget _title(String text) => Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.headlineSmall));

  Widget _primary({required String key, required String label, required VoidCallback? onPressed, bool busy = false}) =>
      UButton(key: ValueKey(key), expand: true, busy: busy, onPressed: onPressed, label: Text(label));

  List<Widget> _about(AppLocalizations l10n) => [
    Semantics(
      header: true,
      child: UniCouBrandText(l10n.welcomeTitle, key: const ValueKey('welcome-title'), style: Theme.of(context).textTheme.headlineSmall!),
    ),
    const SizedBox(height: 8),
    Text(l10n.welcomeBody, style: Theme.of(context).textTheme.bodyLarge),
    const SizedBox(height: 24),
    for (final (icon, title, body) in [
      (AppIcons.userCheck, l10n.welcomeCheckInTitle, l10n.welcomeCheckInBody),
      (AppIcons.messageCircleQuestion, l10n.welcomeLiveTitle, l10n.welcomeLiveBody),
      (AppIcons.clipboardList, l10n.welcomeWorkTitle, l10n.welcomeWorkBody),
      (AppIcons.calendarDays, l10n.welcomeStudyTitle, l10n.welcomeStudyBody),
    ])
      _Point(icon: icon, title: title, body: body),
    const SizedBox(height: 8),
    _primary(key: 'welcome-next', label: l10n.welcomeNext, onPressed: _pushKnown ? _next : null),
    if (widget.trial case final trial?) ...[
      const SizedBox(height: 16),
      Text(trial.note, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
    ],
  ];

  List<Widget> _notifications(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final web = ref.read(pushServiceProvider).webPushAvailable;
    final blocked = _permission == PushPermission.denied;
    return [
      Icon(AppIcons.bell, size: 48, color: context.appColors.accent),
      const SizedBox(height: 16),
      _title(l10n.welcomeNotifyTitle),
      const SizedBox(height: 8),
      Text(l10n.welcomeNotifyBody, style: theme.textTheme.bodyLarge),
      const SizedBox(height: 24),
      if (blocked) ...[
        // The system will not ask again: a "turn on" button would do nothing.
        Text(web ? l10n.webPushBlocked : l10n.welcomeNotifyBlocked, key: const ValueKey('welcome-notify-blocked')),
        const SizedBox(height: 16),
        _primary(key: 'welcome-next', label: l10n.welcomeNext, onPressed: _later),
      ] else ...[
        _primary(key: 'welcome-notify-on', label: l10n.welcomeNotifyEnable, busy: _busy, onPressed: _busy ? null : _turnOn),
        const SizedBox(height: 8),
        UButton.quiet(
          key: const ValueKey('welcome-notify-later'),
          expand: true,
          onPressed: _busy ? null : _later,
          label: Text(l10n.welcomeNotifyLater),
        ),
        const SizedBox(height: 8),
        Text(
          web ? l10n.welcomeNotifyLaterWeb : l10n.welcomeNotifyLaterSystem,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    ];
  }

  List<Widget> _roles(AppLocalizations l10n) {
    final trial = widget.trial;
    // In a trial nobody becomes a teacher, so nothing is asked for.
    final teacher = _role == WelcomeRole.teacher && trial == null;
    void select(WelcomeRole role) => setState(() {
      _role = role;
      _error = null;
    });
    return [
      _title(l10n.welcomeRoleTitle),
      const SizedBox(height: 16),
      _RoleCard(
        key: const ValueKey('welcome-role-student'),
        icon: AppIcons.user,
        title: l10n.welcomeStudentTitle,
        body: l10n.welcomeStudentBody,
        selected: _role == WelcomeRole.student,
        onTap: _busy ? null : () => select(WelcomeRole.student),
      ),
      const SizedBox(height: 12),
      _RoleCard(
        key: const ValueKey('welcome-role-teacher'),
        icon: AppIcons.graduationCap,
        title: l10n.welcomeIAmTeacher,
        body: l10n.welcomeTeacherBody,
        selected: _role == WelcomeRole.teacher,
        onTap: _busy ? null : () => select(WelcomeRole.teacher),
      ),
      if (teacher) ...[
        const SizedBox(height: 16),
        TeacherConsent(ticked: _ticked, onChanged: _busy ? null : (v) => setState(() => _ticked = v)),
      ],
      ErrorBanner(error: _error),
      const SizedBox(height: 24),
      if (teacher)
        _primary(
          key: 'welcome-become-teacher',
          label: l10n.teacherApplyTitle,
          busy: _busy,
          onPressed: _ticked && !_busy ? _becomeTeacher : null,
        )
      else
        _primary(
          key: 'welcome-finish',
          label: l10n.welcomeContinue,
          onPressed: switch (_role) {
            final role? => trial == null ? _close : () => trial.start(role),
            null => null,
          },
        ),
      if ((trial, _role) case (final trial?, final role?)) ...[
        const SizedBox(height: 24),
        Semantics(header: true, child: Text(trial.featuresTitle, style: Theme.of(context).textTheme.titleMedium)),
        const SizedBox(height: 8),
        for (final (i, f) in trial.features(role).indexed)
          UListRow(
            key: ValueKey('welcome-feature-${role.name}-$i'),
            first: i == 0,
            leading: Icon(f.icon, color: context.appColors.accent),
            title: Text(f.title),
            subtitle: Text(f.body),
            trailing: Icon(AppIcons.chevronRight, color: context.appColors.muted),
            onTap: () => trial.start(role, path: f.path),
          ),
      ],
    ];
  }
}

/// One thing UniCou does, on the first step.
class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: context.appColors.accent),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  Text(body, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Student or teacher. Selecting only selects; the mark at the end says which without relying on colour.
class _RoleCard extends StatelessWidget {
  const _RoleCard({super.key, required this.icon, required this.title, required this.body, required this.selected, required this.onTap});
  final IconData icon;
  final String title;
  final String body;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: UObjectCard(
          selected: selected,
          frame: selected ? c.accent : null,
          onTap: onTap,
          enabled: onTap != null,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: c.accent),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(body, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(selected ? AppIcons.circleCheck : AppIcons.circle, color: selected ? c.accent : c.muted),
            ],
          ),
        ),
      ),
    );
  }
}
