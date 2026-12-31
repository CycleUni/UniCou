import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../brand/unicou_mark.dart';

/// What the picture on the sign-in page (SDD §22.113) and the welcome page (§22.109) shows.
enum WelcomeSceneKind { about, notifications, student, teacher }

/// Whether a window of [size] has the scene beside the text; others have it above, or not at all.
bool welcomeSceneBeside(Size size) => size.width >= 700 && size.width > size.height;

/// Above this text size the scene over the text gives its place to the text.
bool welcomeTextTooLarge(BuildContext context) => MediaQuery.textScalerOf(context).scale(14) / 14 > 1.4;

/// The pale blue behind the scenes.
Color welcomeStageColor(BuildContext context) {
  final c = context.appColors;
  return Theme.of(context).brightness == Brightness.dark ? c.accentSoft : Color.lerp(c.accentSoft, c.accent, 0.05)!;
}

/// A few of the app's own cards with made-up content, coming in one after another when the scene opens. It is a picture: drawn
/// in a fixed box and scaled to its space, so it leaves the text size setting alone, and it is not read out (the page's text
/// says the same).
class WelcomeScene extends StatefulWidget {
  const WelcomeScene(this.kind, {super.key});
  final WelcomeSceneKind kind;

  Size get _size => Size(342, kind == WelcomeSceneKind.notifications ? 236 : 354);

  /// How much larger than drawn it may get on a wide window.
  static const maxScale = 1.45;

  @override
  State<WelcomeScene> createState() => _WelcomeSceneState();
}

class _WelcomeSceneState extends State<WelcomeScene> with SingleTickerProviderStateMixin {
  /// Between one card and the next.
  static const _step = Duration(milliseconds: 80);
  static const _most = 4;
  static final _total = AppMotion.slow + _step * (_most - 1);

  late final AnimationController _enter = AnimationController(vsync: this, duration: _total);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _enter.value = 1;
    } else if (_enter.isDismissed) {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  /// [child] as the [index]th to come in.
  Widget _in(int index, Widget child) {
    final total = _total.inMilliseconds;
    final start = _step.inMilliseconds * index;
    final t = CurvedAnimation(
      parent: _enter,
      curve: Interval(start / total, (start + AppMotion.slow.inMilliseconds) / total, curve: AppMotion.curve),
    );
    return FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(t),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: MediaQuery.withNoTextScaling(
          child: Center(
            // No larger than this; smaller where there is less room.
            child: SizedBox.fromSize(
              size: widget._size * WelcomeScene.maxScale,
              child: FittedBox(
                child: SizedBox.fromSize(
                  size: widget._size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: switch (widget.kind) {
                      WelcomeSceneKind.about => _about(l10n),
                      WelcomeSceneKind.notifications => _notifications(l10n),
                      WelcomeSceneKind.student => _student(l10n),
                      WelcomeSceneKind.teacher => _teacher(l10n),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _about(AppLocalizations l10n) {
    final c = context.appColors;
    return [
      Positioned(
        left: 0,
        top: 7,
        width: 248,
        child: _in(
          0,
          _Line(
            icon: AppIcons.check,
            color: c.success,
            ground: c.successContainer,
            title: l10n.welcomeDemoCheckedIn,
            body: '${l10n.welcomeDemoCourseA} · 09:12',
          ),
        ),
      ),
      Positioned(right: 0, top: 83, width: 270, child: _in(1, const _Answers())),
      Positioned(
        left: 0,
        top: 208,
        width: 248,
        child: _in(
          2,
          _Line(
            icon: AppIcons.clipboardList,
            color: c.brick,
            ground: c.brickSoft,
            title: l10n.welcomeDemoWork,
            body: l10n.welcomeDemoDue,
            bodyColor: c.onBrickSoft,
          ),
        ),
      ),
      Positioned(
        right: 0,
        top: 284,
        width: 256,
        child: _in(
          3,
          _Line(
            icon: AppIcons.calendarDays,
            color: c.accent,
            ground: c.accentSoft,
            title: l10n.welcomeDemoNext(l10n.welcomeDemoCourseC),
            body: '10:10 · ${l10n.welcomeDemoRoom}',
          ),
        ),
      ),
    ];
  }

  List<Widget> _notifications(AppLocalizations l10n) => [
    for (final (i, (course, text, time)) in [
      (l10n.welcomeDemoCourseA, '${l10n.welcomeDemoWork} · ${l10n.welcomeDemoDue}', l10n.welcomeDemoNow),
      (l10n.welcomeDemoCourseB, l10n.welcomeDemoAnnouncement, l10n.welcomeDemoHourAgo),
      (l10n.welcomeDemoCourseC, l10n.welcomeDemoGrades, l10n.homeRelYesterday),
    ].indexed)
      Positioned(
        left: 0,
        right: 0,
        top: 4.0 + 82 * i,
        child: _in(
          i,
          Opacity(
            opacity: 1 - 0.18 * i,
            child: Transform.scale(
              scale: 1 - 0.06 * i,
              child: _Push(course: course, text: text, time: time),
            ),
          ),
        ),
      ),
  ];

  List<Widget> _student(AppLocalizations l10n) {
    final c = context.appColors;
    return [
      Positioned(
        left: 71,
        top: 0,
        width: 200,
        height: 354,
        child: _in(
          0,
          _Card(
            radius: 28,
            child: Column(
              children: [
                const SizedBox(height: 32),
                _Dot(icon: AppIcons.check, color: c.success, ground: c.successContainer, size: 88),
                const SizedBox(height: 16),
                Text(l10n.welcomeDemoCheckedIn, style: Theme.of(context).textTheme.titleLarge, maxLines: 1),
                const SizedBox(height: 4),
                Text('${l10n.welcomeDemoCourseA} · 09:12', style: _small(context), maxLines: 1),
              ],
            ),
          ),
        ),
      ),
      Positioned(left: 36, top: 224, width: 270, child: _in(1, const _Answers())),
    ];
  }

  List<Widget> _teacher(AppLocalizations l10n) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return [
      Positioned(
        left: 0,
        right: 0,
        top: 16,
        height: 244,
        child: _in(
          0,
          _Card(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Answers.head(context),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final (label, count) in _Answers.counts)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text('$count', textAlign: TextAlign.center, style: _small(context)),
                                Container(
                                  height: 100 * count / _Answers.most,
                                  decoration: BoxDecoration(
                                    color: count == _Answers.most ? c.accent : c.accent.withValues(alpha: 0.35),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.tag)),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(label, textAlign: TextAlign.center, style: text.titleSmall),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      Positioned(left: 16, right: 16, top: 292, child: _in(1, const _Heads(count: 6, size: 40))),
    ];
  }
}

TextStyle _small(BuildContext context) => Theme.of(context).textTheme.bodySmall!.copyWith(color: context.appColors.muted);

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.radius = AppRadius.object,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? Color.lerp(c.raised, c.accent, 0.16) : c.raised,
        borderRadius: BorderRadius.circular(radius),
        border: dark ? Border.all(color: c.accent.withValues(alpha: 0.22)) : null,
        boxShadow: [
          BoxShadow(
            color: (dark ? c.paper : c.ink).withValues(alpha: dark ? 0.4 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.icon, required this.color, required this.ground, this.size = 36});
  final IconData icon;
  final Color color;
  final Color ground;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: ground, shape: BoxShape.circle),
    child: Icon(icon, color: color, size: size * 0.55),
  );
}

/// A mark, a title and a line under it.
class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.ground, required this.title, required this.body, this.bodyColor});
  final IconData icon;
  final Color color;
  final Color ground;
  final String title;
  final String body;
  final Color? bodyColor;

  @override
  Widget build(BuildContext context) => _Card(
    child: Row(
      children: [
        _Dot(icon: icon, color: color, ground: ground),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                body,
                style: _small(context).copyWith(color: bodyColor),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The answers to one question, as bars.
class _Answers extends StatelessWidget {
  const _Answers();

  static const counts = [('A', 12), ('B', 31), ('C', 7)];
  static const most = 31;
  static const _all = 50;

  static Widget head(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(child: Text(l10n.actItemNo(3), style: Theme.of(context).textTheme.titleSmall, maxLines: 1)),
        Text(l10n.welcomeDemoAnswered(_all), style: _small(context), maxLines: 1),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return _Card(
      child: Column(
        children: [
          head(context),
          for (final (label, count) in counts) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Text(label, style: _small(context).copyWith(color: c.ink)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.tag),
                    child: Container(
                      height: 12,
                      color: c.accentSoft,
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: count / _all,
                        heightFactor: 1,
                        child: ColoredBox(color: count == most ? c.accent : c.accent.withValues(alpha: 0.4)),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: Text('$count', textAlign: TextAlign.right, style: _small(context)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A notification as the system shows it, with the app's icon.
class _Push extends StatelessWidget {
  const _Push({required this.course, required this.text, required this.time});
  final String course;
  final String text;
  final String time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return _Card(
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            // The app icon's own blue, in the dark theme too.
            decoration: BoxDecoration(color: AppTokens.light.accent, borderRadius: BorderRadius.circular(AppRadius.card)),
            child: UniCouMark(size: 40, bodyColor: AppTokens.light.onAccent, spineColor: BrandColors.brickLight),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(course, style: theme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    Text(time, style: _small(context), maxLines: 1),
                  ],
                ),
                Text(text, style: _small(context), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The class in front of the screen.
class _Heads extends StatelessWidget {
  const _Heads({required this.count, required this.size});
  final int count;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      for (var i = 0; i < count; i++)
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: context.appColors.accent.withValues(alpha: 0.45), shape: BoxShape.circle),
        ),
    ],
  );
}

/// The small picture on a role's card: a phone that has checked in, or the question on the screen in front of the class.
class WelcomeRolePicture extends StatelessWidget {
  const WelcomeRolePicture({super.key, required this.teacher});
  final bool teacher;

  static const height = 132.0;
  static const _width = 160.0;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return ExcludeSemantics(
      child: MediaQuery.withNoTextScaling(
        child: Container(
          width: double.infinity,
          height: height,
          color: welcomeStageColor(context),
          child: ClipRect(
            child: FittedBox(
              fit: BoxFit.none,
              child: SizedBox(
                width: _width,
                height: height,
                child: Stack(clipBehavior: Clip.none, children: teacher ? _screen(c) : _phone(context, c)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _phone(BuildContext context, AppColors c) => [
    Positioned(
      left: (_width - 88) / 2,
      top: 20,
      width: 88,
      height: 160,
      child: _Card(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 0),
        child: Column(
          children: [
            _Dot(icon: AppIcons.check, color: c.success, ground: c.successContainer),
            const SizedBox(height: 8),
            FittedBox(
              child: Text(
                AppLocalizations.of(context).welcomeDemoCheckedIn,
                style: Theme.of(context).textTheme.labelMedium!.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    ),
  ];

  List<Widget> _screen(AppColors c) => [
    Positioned(
      left: 16,
      right: 16,
      top: 20,
      height: 80,
      child: _Card(
        radius: AppRadius.card,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (_, count) in _Answers.counts)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Container(
                    height: math.max(8, 54 * count / _Answers.most),
                    color: count == _Answers.most ? c.accent : c.accent.withValues(alpha: 0.35),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    const Positioned(left: 12, right: 12, top: 118, child: _Heads(count: 5, size: 24)),
  ];
}
