import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/push/push_messaging.dart';
import '../../core/push/push_service.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/welcome/welcome_scene.dart';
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
      pageBuilder: (_, animation, secondaryAnimation) => RouteSelectionGate(
        animation: animation,
        secondaryAnimation: secondaryAnimation,
        child: WelcomePage(me: me),
      ),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ),
  );
  session.finishWelcome();
}

enum _Step { about, notifications, role }

enum WelcomeRole { student, teacher }

/// Two steps: notifications, student or teacher. What UniCou is, the sign-in page has said (SDD §22.113). Back goes one step
/// back; it never leaves the page, which only finishing does.
class WelcomePage extends ConsumerStatefulWidget {
  const WelcomePage({super.key, required SignedIn this.me}) : onStart = null;

  /// Without an account, which is only the demo (lib/demo/demo_welcome.dart): it has no sign-in page, so what UniCou is
  /// comes first here; no notifications step, and either role starts at once.
  const WelcomePage.demo({super.key, required void Function(WelcomeRole role) this.onStart}) : me = null;

  final SignedIn? me;
  final void Function(WelcomeRole role)? onStart;

  /// The column's width on wide windows.
  static const maxWidth = 480.0;

  /// Below this height the scene over the text gives its place to the text.
  static const sceneMinHeight = 540.0;

  /// Below this width the last step has its button at the bottom, in reach of a thumb.
  static const wideButton = 600.0;

  /// How long the page waits for push to start before it goes on without the notifications step.
  static const pushTimeout = Duration(seconds: 3);

  @override
  ConsumerState<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends ConsumerState<WelcomePage> {
  /// Null until the person has moved: the first step, whichever that is.
  _Step? _at;
  _Step get _step => _at ?? _steps.first;

  /// What the device says about notifications, null when push is not available; [_pushKnown] once it has said.
  PushPermission? _permission;
  bool _pushKnown = false;

  WelcomeRole? _role;
  bool _ticked = false;
  bool _busy = false;
  Object? _error;

  List<_Step> get _steps => [
    if (widget.me == null) _Step.about,
    if (_permission != null && _permission != PushPermission.granted) _Step.notifications,
    _Step.role,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.me == null) {
      _pushKnown = true;
    } else {
      unawaited(_readPush());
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

  void _go(_Step step) => setState(() => _at = step);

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
      _at = _Step.role;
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
            body: LayoutBuilder(
              builder: (context, box) {
                final size = box.biggest;
                // Which step is first is not known yet.
                if (!_pushKnown) return const Center(key: ValueKey('welcome-wait'), child: USpinner());
                if (welcomeSceneBeside(size)) return _beside(l10n);
                final scene = _step != _Step.role && !welcomeTextTooLarge(context) && size.height >= WelcomePage.sceneMinHeight;
                return scene ? _above(l10n) : _plain(l10n);
              },
            ),
          ),
        ),
      ),
    );
  }

  /// The scene on the left, the step on the right.
  Widget _beside(AppLocalizations l10n) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: ColoredBox(
          color: welcomeStageColor(context),
          child: SafeArea(right: false, child: _scene()),
        ),
      ),
      Expanded(
        child: SafeArea(
          left: false,
          child: FillScrollable(
            key: ValueKey(_step),
            child: _column(Column(mainAxisSize: MainAxisSize.min, children: [_bar(l10n), _content(_stepContent(l10n), top: 16)])),
          ),
        ),
      ),
    ],
  );

  /// The scene over the step. The scene takes what the text leaves; when that is too little, the page scrolls.
  Widget _above(AppLocalizations l10n) => CustomScrollView(
    // A new step starts at its top.
    key: ValueKey(_step),
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: welcomeStageColor(context),
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      _column(_bar(l10n)),
                      // Only positioned: it asks for no height of its own.
                      Expanded(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 160),
                          child: Stack(children: [Positioned.fill(child: _scene())]),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(top: false, child: _column(_content(_stepContent(l10n), top: 24))),
          ],
        ),
      ),
    ],
  );

  /// Without a scene above: the roles, which have their own pictures, and any step on a small screen or with large text.
  Widget _plain(AppLocalizations l10n) => SafeArea(
    child: Column(
      children: [
        _column(_bar(l10n)),
        Expanded(
          child: _step == _Step.role && MediaQuery.sizeOf(context).width < WelcomePage.wideButton
              ? _buttonAtBottom(_stepContent(l10n))
              : FillScrollable(key: ValueKey(_step), child: _column(_content(_stepContent(l10n)))),
        ),
      ],
    ),
  );

  /// The last of [children] at the bottom of the screen, or under the others when they fill it.
  Widget _buttonAtBottom(List<Widget> children) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      key: ValueKey(_step),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _column(_content(children.sublist(0, children.length - 1), bottom: 0)),
            _column(_content([children.last], top: 0)),
          ],
        ),
      ),
    ),
  );

  double get _gutter => MediaQuery.sizeOf(context).width < 360 ? 16 : 24;

  Widget _content(List<Widget> children, {double top = 8, double bottom = 24}) => Padding(
    padding: EdgeInsets.fromLTRB(_gutter, top, _gutter, bottom),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );

  List<Widget> _stepContent(AppLocalizations l10n) => switch (_step) {
    _Step.about => _about(l10n),
    _Step.notifications => _notifications(l10n),
    _Step.role => _roles(l10n),
  };

  Widget _scene() {
    final kind = switch ((_step, _role)) {
      (_Step.about, _) || (_Step.role, null) => WelcomeSceneKind.about,
      (_Step.notifications, _) => WelcomeSceneKind.notifications,
      (_Step.role, WelcomeRole.student) => WelcomeSceneKind.student,
      (_Step.role, WelcomeRole.teacher) => WelcomeSceneKind.teacher,
    };
    // Another scene comes in anew.
    return Padding(
      padding: EdgeInsets.fromLTRB(_gutter, 8, _gutter, 24),
      child: WelcomeScene(kind, key: ValueKey(kind)),
    );
  }

  /// Back, from the second step on, and how far along the page is; empty when there is only one step.
  Widget _bar(AppLocalizations l10n) {
    final c = context.appColors;
    final steps = _steps;
    final at = steps.indexOf(_step);
    if (steps.length == 1) return const SizedBox(height: 56);
    return Container(
      height: 56,
      // The arrow lines up with the text, not the button around it.
      padding: EdgeInsets.only(left: at > 0 ? _gutter - 12 : _gutter, right: _gutter),
      child: Row(
        children: [
          if (at > 0) ...[UBackButton(key: const ValueKey('welcome-back'), onPressed: _busy ? null : _back), const SizedBox(width: 8)],
          Expanded(
            child: Semantics(
              label: l10n.welcomeProgress(at + 1, steps.length),
              container: true,
              child: Row(
                spacing: 8,
                children: [
                  for (var i = 0; i < steps.length; i++)
                    Expanded(
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: i <= at ? c.accent : c.accent.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(AppRadius.tag),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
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
    _primary(key: 'welcome-next', label: l10n.welcomeNext, onPressed: _next),
  ];

  List<Widget> _notifications(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final web = ref.read(pushServiceProvider).webPushAvailable;
    final blocked = _permission == PushPermission.denied;
    return [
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
    final onStart = widget.onStart;
    // In the demo nobody becomes a teacher, so nothing is asked for.
    final teacher = _role == WelcomeRole.teacher && onStart == null;
    void select(WelcomeRole role) => setState(() {
      _role = role;
      _error = null;
    });
    return [
      _title(l10n.welcomeRoleTitle),
      const SizedBox(height: 16),
      _RoleCards([
        _RoleCard(
          key: const ValueKey('welcome-role-student'),
          teacher: false,
          title: l10n.welcomeStudentTitle,
          body: l10n.welcomeStudentBody,
          selected: _role == WelcomeRole.student,
          dimmed: _role == WelcomeRole.teacher,
          onTap: _busy ? null : () => select(WelcomeRole.student),
        ),
        _RoleCard(
          key: const ValueKey('welcome-role-teacher'),
          teacher: true,
          title: l10n.welcomeIAmTeacher,
          body: l10n.welcomeTeacherBody,
          selected: _role == WelcomeRole.teacher,
          dimmed: _role == WelcomeRole.student,
          onTap: _busy ? null : () => select(WelcomeRole.teacher),
        ),
      ]),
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
            final role? => onStart == null ? _close : () => onStart(role),
            null => null,
          },
        ),
    ];
  }
}

/// The two roles side by side; under each other where a card would be too narrow for its text.
class _RoleCards extends StatelessWidget {
  const _RoleCards(this.cards);
  final List<_RoleCard> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (box.maxWidth / scale < 280) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: cards);
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [for (final card in cards) Expanded(child: card)],
        ),
      );
    },
  );
}

/// Student or teacher. Selecting only selects; the mark in the corner says which without relying on colour.
class _RoleCard extends StatelessWidget {
  const _RoleCard({
    super.key,
    required this.teacher,
    required this.title,
    required this.body,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });
  final bool teacher;
  final String title;
  final String body;
  final bool selected;

  /// The other one is selected.
  final bool dimmed;
  final VoidCallback? onTap;

  static const _frame = 2.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: UObjectCard(
          frame: selected ? c.accent : null,
          frameWidth: _frame,
          onTap: onTap,
          enabled: onTap != null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  AnimatedOpacity(
                    opacity: dimmed ? 0.45 : 1,
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.base,
                    // Inside the frame, which is drawn behind it.
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(_frame, _frame, _frame, 0),
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.object - _frame)),
                        child: WelcomeRolePicture(teacher: teacher),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: c.raised, shape: BoxShape.circle),
                      child: Icon(selected ? AppIcons.circleCheck : AppIcons.circle, color: selected ? c.accent : c.muted),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(body, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
