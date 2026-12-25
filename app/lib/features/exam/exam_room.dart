import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/fold_split.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/theme_mode.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../activities/activity_models.dart';
import '../activities/item_sections.dart';
import 'draft_controller.dart';
import 'exam_head.dart';

/// The student's paper cut into pages of [pageSize] questions (null: all on one page), in the order given. Always at
/// least one page.
List<List<ActivityItem>> examPages(List<ActivityItem> items, int? pageSize) {
  if (pageSize == null || pageSize < 1 || items.length <= pageSize) return [items];
  return [for (var i = 0; i < items.length; i += pageSize) items.sublist(i, (i + pageSize).clamp(0, items.length))];
}

/// How a question stands in the question list. Its number is its place in the paper plus one.
typedef ExamRoomQuestion = ({bool answered, bool marked, bool onPage});

/// The bar under the paper. [onPrevious] and [onNext] null: there is no such page. [finish] takes the place of "next",
/// [back] that of "previous".
@immutable
class ExamRoomSteps {
  const ExamRoomSteps({this.paged = true, this.onPrevious, this.onNext, this.finish, this.back});

  /// False: one page only, neither previous nor next.
  final bool paged;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final Widget? finish;
  final Widget? back;
}

/// The frame of an exam, used by nothing else in the App: who writes what, the time and the draft above the paper; pages
/// and the question list below it, the list beside it on a wide window. It holds no answers: the paper ([child]) and
/// everything the frame shows are given. Not [active] (handed in, closed): the paper alone.
class ExamRoom extends StatefulWidget {
  const ExamRoom({
    super.key,
    required this.active,
    required this.title,
    required this.who,
    required this.child,
    this.time,
    this.protection,
    this.draft,
    this.questions,
    this.sections = const [],
    this.steps = const ExamRoomSteps(paged: false),
    this.onQuestion,
  });

  final bool active;
  final String title;

  /// The student's name and number.
  final String who;

  /// Stays mounted as long as the room is [active] (null: no limit).
  final ExamTime? time;

  /// What protects the exam, beside the title; `short` where there is no room for its words.
  final Widget Function(bool short)? protection;
  final ValueListenable<DraftStatus>? draft;

  /// Null: the paper does not show yet, so there is no list and no bar under it.
  final List<ExamRoomQuestion>? questions;

  /// The part each question belongs to (null: none), in the same order; empty: the paper has no parts.
  final List<String?> sections;
  final ExamRoomSteps steps;

  /// Picked in the list (index in the paper).
  final ValueChanged<int>? onQuestion;
  final Widget child;

  /// From this width on the list stands beside the paper, unless the student folded it away.
  static const panelFrom = 900.0;

  @override
  State<ExamRoom> createState() => ExamRoomState();
}

class ExamRoomState extends State<ExamRoom> {
  /// Moves with the time when the bar changes shape, so its clock is never started anew.
  final _timeKey = GlobalKey();

  /// The list beside the paper is folded away; the button in the bar under the paper brings it back.
  bool _folded = false;
  final _foldButton = FocusNode();
  final _listButton = FocusNode();

  /// The focus goes from the button that is gone to the one that undoes it.
  void _fold(bool folded) {
    setState(() => _folded = folded);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) (folded ? _listButton : _foldButton).requestFocus();
    });
  }

  /// Inside the open sheet.
  BuildContext? _sheet;

  /// The page's head, and whether this bar asked to carry it.
  ExamHeadScope? _head;
  bool _merged = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _head = ExamHeadScope.of(context);
  }

  void _merge(bool on) {
    if (on == _merged) return;
    _merged = on;
    _head?.merge(on);
  }

  @override
  void didUpdateWidget(ExamRoom oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _merge(false);
    if (!widget.active || widget.questions == null) closeList();
  }

  @override
  void dispose() {
    _merge(false);
    closeList();
    _foldButton.dispose();
    _listButton.dispose();
    super.dispose();
  }

  /// Takes the sheet with the question list away: what lies under it has something to say, or is gone.
  void closeList() {
    final sheet = _sheet;
    if (sheet == null) return;
    _sheet = null;
    // Not while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!sheet.mounted) return;
      final route = ModalRoute.of(sheet);
      if (route == null || !route.isActive) return;
      route.isCurrent ? Navigator.of(sheet).pop() : Navigator.of(sheet).removeRoute(route);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _openList() async {
    final picked = await showUSheet<int>(
      context: context,
      builder: (context) {
        _sheet = context;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: _QuestionList(
            questions: widget.questions ?? const [],
            sections: widget.sections,
            onQuestion: (i) => Navigator.of(context).pop(i),
          ),
        );
      },
    );
    _sheet = null;
    if (picked != null && mounted && widget.active) widget.onQuestion?.call(picked);
  }

  @override
  Widget build(BuildContext context) => OneSideOfFold(
    child: LayoutBuilder(
      builder: (context, room) {
        final questions = widget.active ? widget.questions : null;
        final beside = questions != null && room.maxWidth >= ExamRoom.panelFrom;
        final panel = beside && !_folded;
        // The keyboard is up on a phone on its side: only the line with the time is left beside the field.
        final tight = room.maxHeight < 200;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              key: const ValueKey('exam-room-main'),
              child: LayoutBuilder(
                builder: (context, main) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.active) _top(context, main.maxWidth, main.maxHeight, tight: tight),
                    Expanded(
                      key: const ValueKey('exam-room-paper'),
                      child: Align(alignment: Alignment.topCenter, child: widget.child),
                    ),
                    if (questions != null && !tight)
                      _StepBar(
                        steps: widget.steps,
                        questions: questions,
                        width: main.maxWidth,
                        listFocus: _listButton,
                        onList: panel
                            ? null
                            : beside
                            ? () => _fold(false)
                            : _openList,
                      ),
                  ],
                ),
              ),
            ),
            if (panel)
              _Edge(
                edge: AxisDirection.left,
                child: SizedBox(
                  width: 264,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: _QuestionList(
                      questions: questions,
                      sections: widget.sections,
                      onQuestion: (i) => widget.onQuestion?.call(i),
                      foldFocus: _foldButton,
                      onFold: () => _fold(true),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _top(BuildContext context, double fullWidth, double height, {required bool tight}) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final head = _head;
    // The page's buttons stand in this bar, except on a narrow window: words beside the title and the time do not fit there.
    _merge(head != null && (head.actions.isEmpty || fullWidth / scale >= 800));
    final taken = head != null && _merged && head.taken;
    final leading = taken ? head.leading : null;
    final width = leading == null ? fullWidth : fullWidth - context.ui.minTarget;
    final wide = width / scale >= 560;
    // Too little height for more than one line.
    final low = height < (scale > 1.5 ? 420 : 360);
    final title = Semantics(
      header: true,
      child: Text(widget.title, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    final who = Text(
      widget.who,
      key: const ValueKey('exam-who'),
      style: text.labelMedium?.copyWith(color: c.inkSoft),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final time = widget.time == null
        ? null
        : KeyedSubtree(
            key: _timeKey,
            child: _TimeSlot(tight: tight, child: widget.time!),
          );
    final draft = widget.draft == null
        ? const SizedBox.shrink()
        : ValueListenableBuilder<DraftStatus>(valueListenable: widget.draft!, builder: (context, st, _) => _DraftLine(st));
    final protection = tight ? null : widget.protection?.call(width / scale < 800);
    final startPad = leading == null ? 16.0 : 4.0;
    const endPad = 16.0;
    final vPad = tight ? 0.0 : 4.0;
    final trailing = <Widget>[
      // On a very narrow window the exam's name needs the room more; the account page has the setting too.
      if (!tight && fullWidth / scale >= 360) const _AppearanceButton(),
      if (taken) ...head.actions,
    ];
    final Widget barChild;
    if (low && !wide) {
      barChild = Padding(
        padding: EdgeInsetsDirectional.fromSTEB(startPad, vPad, endPad, vPad),
        child: Row(
          children: [
            ?leading,
            Expanded(
              child: Row(
                children: [
                  Expanded(child: Center(child: draft)),
                  ?protection,
                  if (time != null)
                    Flexible(
                      flex: 3,
                      child: Align(alignment: AlignmentDirectional.centerEnd, child: time),
                    ),
                ],
              ),
            ),
            ...trailing,
          ],
        ),
      );
    } else if (wide) {
      final titleGroup = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          if (low) ...[
            Flexible(child: title),
            Flexible(child: who),
          ] else
            Flexible(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [title, who]),
            ),
          ?protection,
        ],
      );
      barChild = Padding(
        padding: EdgeInsetsDirectional.fromSTEB(startPad, vPad, endPad, vPad),
        child: _WideBarLayout(
          startPadding: startPad,
          endPadding: endPad,
          children: [
            leading == null
                ? titleGroup
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      leading,
                      Flexible(child: titleGroup),
                    ],
                  ),
            draft,
            Row(mainAxisSize: MainAxisSize.min, children: [?time, ...trailing]),
          ],
        ),
      );
    } else {
      final Widget body;
      if (width / scale >= 300) {
        body = Row(
          spacing: 8,
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [title, who]),
                  ),
                  ?protection,
                ],
              ),
            ),
            if (time != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width * 0.55),
                child: time,
              ),
          ],
        );
      } else {
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: title),
                ?protection,
              ],
            ),
            who,
            if (time != null) Align(alignment: AlignmentDirectional.centerEnd, child: time),
          ],
        );
      }
      barChild = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(startPad, vPad, endPad, widget.draft == null ? vPad : 0),
            child: Row(
              children: [
                ?leading,
                Expanded(child: body),
                ...trailing,
              ],
            ),
          ),
          if (widget.draft != null)
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(16, 0, 16, vPad),
              child: Center(child: draft),
            ),
        ],
      );
    }
    // Chrome, not content: never part of a text selection.
    return SelectionContainer.disabled(
      child: _Edge(key: const ValueKey('exam-answer-bar'), edge: AxisDirection.down, child: barChild),
    );
  }
}

/// Three-slot wide top bar that centres the middle child (the draft status) on the whole bar when there is room, and
/// shifts or ellipsizes rather than overlapping when either side grows into it.
class _WideBarLayout extends MultiChildRenderObjectWidget {
  const _WideBarLayout({required this.startPadding, required this.endPadding, required super.children});

  final double startPadding;
  final double endPadding;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWideBar(startPadding: startPadding, endPadding: endPadding, textDirection: Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, _RenderWideBar renderObject) {
    renderObject
      ..startPadding = startPadding
      ..endPadding = endPadding
      ..textDirection = Directionality.of(context);
  }
}

class _WideBarParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderWideBar extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _WideBarParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _WideBarParentData> {
  _RenderWideBar({required this._startPadding, required this._endPadding, required this._textDirection});

  static const _gap = 16.0;

  double _startPadding;
  set startPadding(double value) {
    if (_startPadding == value) return;
    _startPadding = value;
    markNeedsLayout();
  }

  double _endPadding;
  set endPadding(double value) {
    if (_endPadding == value) return;
    _endPadding = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _WideBarParentData) child.parentData = _WideBarParentData();
  }

  @override
  void performLayout() {
    final start = firstChild!;
    final middle = childAfter(start)!;
    final end = lastChild!;

    final availW = constraints.maxWidth;
    final maxH = constraints.maxHeight;
    final fullW = availW + _startPadding + _endPadding;
    // Centre of the whole bar in directional coordinates from the start edge of this padded box.
    final centerS = fullW / 2 - _startPadding;

    end.layout(BoxConstraints(maxWidth: availW, maxHeight: maxH), parentUsesSize: true);
    final endW = end.size.width;
    final maxMidEnd = availW - endW - (endW > 0 ? _gap : 0);

    middle.layout(BoxConstraints(maxWidth: math.max(0.0, maxMidEnd), maxHeight: maxH), parentUsesSize: true);
    var midW = middle.size.width;
    final hasMid = midW > 0;

    final startLimit = math.max(0.0, maxMidEnd - (hasMid ? _gap : 0));
    start.layout(BoxConstraints(maxWidth: startLimit, maxHeight: maxH), parentUsesSize: true);
    var startW = start.size.width;

    final double midS;
    if (!hasMid) {
      midS = 0;
    } else {
      final idealMidStart = centerS - midW / 2;
      final idealMidEnd = centerS + midW / 2;
      final minMidStart = startW > 0 ? startW + _gap : 0.0;

      if (idealMidStart >= minMidStart && idealMidEnd <= maxMidEnd) {
        midS = idealMidStart;
      } else if (minMidStart + midW <= maxMidEnd) {
        midS = idealMidStart < minMidStart ? minMidStart : maxMidEnd - midW;
      } else {
        final rem = math.max(0.0, maxMidEnd - (startW > 0 ? _gap : 0));
        final startBudget = math.max(rem * 0.6, rem - midW);
        if (startW > startBudget) {
          start.layout(BoxConstraints(maxWidth: startBudget, maxHeight: maxH), parentUsesSize: true);
          startW = start.size.width;
        }
        final midBudget = math.max(0.0, maxMidEnd - (startW > 0 ? startW + _gap : 0));
        if (midW > midBudget) {
          middle.layout(BoxConstraints(maxWidth: midBudget, maxHeight: maxH), parentUsesSize: true);
          midW = middle.size.width;
        }
        midS = startW > 0 ? startW + _gap : 0.0;
      }
    }

    final barH = math.max(start.size.height, math.max(middle.size.height, end.size.height));
    size = constraints.constrain(Size(availW, barH));

    void place(RenderBox child, double startOffset) {
      final x = _textDirection == TextDirection.ltr ? startOffset : availW - startOffset - child.size.width;
      final y = (size.height - child.size.height) / 2;
      (child.parentData! as _WideBarParentData).offset = Offset(x, y);
    }

    place(start, 0);
    place(middle, midS);
    place(end, availW - endW);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}

/// Light or dark, the App's own setting on this device: an exam browser has no way to the account page.
class _AppearanceButton extends ConsumerWidget {
  const _AppearanceButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return UIconButton(
      key: const ValueKey('exam-appearance'),
      icon: dark ? AppIcons.sun : AppIcons.moon,
      size: AppIconSize.md,
      tooltip: dark ? l10n.appearanceToLight : l10n.appearanceToDark,
      onPressed: () => ref.read(appearanceProvider.notifier).set(dark ? AppearancePref.light : AppearancePref.dark),
    );
  }
}

/// Paper ground with a line on one side.
class _Edge extends StatelessWidget {
  const _Edge({super.key, required this.edge, required this.child});
  final AxisDirection edge;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final line = BorderSide(color: c.line, width: context.ui.lineWidth);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.paper,
        border: switch (edge) {
          AxisDirection.up => Border(top: line),
          AxisDirection.down => Border(bottom: line),
          AxisDirection.left => Border(left: line),
          AxisDirection.right => Border(right: line),
        },
      ),
      child: child,
    );
  }
}

/// Large text in a narrow bar: the time shrinks rather than runs off the edge.
class _TimeSlot extends StatelessWidget {
  const _TimeSlot({required this.tight, required this.child});
  final bool tight;
  final Widget child;

  @override
  Widget build(BuildContext context) => _Tight(
    tight: tight,
    child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: child),
  );
}

/// Whether there is only room for the digits, not for a button.
class _Tight extends InheritedWidget {
  const _Tight({required this.tight, required super.child});
  final bool tight;

  @override
  bool updateShouldNotify(_Tight old) => old.tight != tight;
}

/// The time left, and the button that hides it. Hiding is for the eyes only: the [Countdown] stays mounted, so it still
/// speaks its notices and calls [onDone]. In the last five minutes the time shows and cannot be hidden.
class ExamTime extends StatefulWidget {
  const ExamTime({super.key, required this.endsAt, required this.offsetMs, required this.onDone});

  final int endsAt;
  final int offsetMs;
  final VoidCallback onDone;

  static const last = Duration(minutes: 5);

  @override
  State<ExamTime> createState() => _ExamTimeState();
}

class _ExamTimeState extends State<ExamTime> {
  final _toggle = FocusNode();
  late final Timer _tick;
  bool _hidden = false;
  late bool _late = _isLate;

  bool get _isLate => widget.endsAt - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs) <= ExamTime.last.inMilliseconds;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isLate != _late) setState(_check);
    });
  }

  @override
  void didUpdateWidget(ExamTime old) {
    super.didUpdateWidget(old);
    _check();
  }

  void _check() {
    _late = _isLate;
    if (_late) _hidden = false;
  }

  @override
  void dispose() {
    _tick.cancel();
    _toggle.dispose();
    super.dispose();
  }

  void _set(bool hidden) {
    setState(() => _hidden = hidden);
    // The other button takes the focus over.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _toggle.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tight = context.dependOnInheritedWidgetOfExactType<_Tight>()?.tight ?? false;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Visibility(
          key: const ValueKey('exam-time'),
          visible: !_hidden,
          maintainState: true,
          child: Countdown(
            key: ValueKey('exam-cd-${widget.endsAt}'),
            endsAt: widget.endsAt,
            offsetMs: widget.offsetMs,
            style: Theme.of(context).textTheme.titleLarge,
            urgentWithin: ExamTime.last,
            urgentColor: context.appColors.brick,
            // Its words stand where the button was: no room is kept for them before.
            urgentLabel: _late ? l10n.examTimeLow : null,
            semanticsLabel: l10n.examTimeLeftSemantics,
            announcements: [
              CountdownAnnouncement(ExamTime.last, l10n.examTimeLeftFiveMin),
              CountdownAnnouncement(const Duration(minutes: 1), l10n.examTimeLeftOneMin),
            ],
            onDone: widget.onDone,
          ),
        ),
        if (!_late && !tight)
          _hidden
              ? UButton.quiet(
                  key: const ValueKey('exam-time-show'),
                  focusNode: _toggle,
                  icon: AppIcons.eye,
                  label: Text(l10n.examTimeShow),
                  onPressed: () => _set(false),
                )
              : UIconButton(
                  key: const ValueKey('exam-time-hide'),
                  focusNode: _toggle,
                  icon: AppIcons.eyeOff,
                  size: AppIconSize.md,
                  tooltip: l10n.examTimeHide,
                  onPressed: () => _set(true),
                ),
      ],
    );
  }
}

/// hh:mm of the local time [ms] (the line changes once a minute, so a screen reader is not told at every save).
String _hourMinute(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// The local backup: "saved hh:mm", or a warning when this device could not keep the answers.
class _DraftLine extends StatelessWidget {
  const _DraftLine(this.status);
  final DraftStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final style = Theme.of(context).textTheme.labelMedium;
    if (status.failed) {
      return Semantics(
        liveRegion: true,
        child: Row(
          key: const ValueKey('exam-draft-failed'),
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(AppIcons.circleAlert, size: AppIconSize.xs, color: c.brick),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                l10n.examDraftSaveFailed,
                style: style?.copyWith(color: c.brick),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }
    final at = status.savedAt;
    final line = Text(
      l10n.examDraftSavedAt(at == null ? '00:00' : _hourMinute(at)),
      key: at == null ? null : const ValueKey('exam-draft-saved'),
      style: style?.copyWith(color: c.inkSoft),
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    // Its line is kept from the start: appearing on the first answer, it moved the options under the finger.
    return at == null
        ? ExcludeSemantics(child: Visibility.maintain(visible: false, child: line))
        : Semantics(liveRegion: true, child: line);
  }
}

class _StepBar extends StatelessWidget {
  const _StepBar({required this.steps, required this.questions, required this.width, required this.listFocus, required this.onList});
  final ExamRoomSteps steps;
  final List<ExamRoomQuestion> questions;
  final double width;
  final FocusNode listFocus;

  /// Null: the list is beside the paper.
  final VoidCallback? onList;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final roomy = width / (MediaQuery.textScalerOf(context).scale(10) / 10) >= 370;
    final answered = questions.where((q) => q.answered).length;
    Widget step(String key, String label, IconData icon, VoidCallback? onPressed) => roomy
        ? UButton.quiet(key: ValueKey(key), onPressed: onPressed, icon: icon, label: Text(label))
        : UIconButton(key: ValueKey(key), onPressed: onPressed, icon: icon, tooltip: label);
    Widget side(Widget child) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width * 0.36),
      child: child,
    );
    return UKeepClear(
      child: SelectionContainer.disabled(
        child: _Edge(
          key: const ValueKey('exam-step-bar'),
          edge: AxisDirection.up,
          child: SafeArea(
            top: false,
            left: false,
            right: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  if (steps.back case final back?)
                    side(back)
                  else if (steps.paged)
                    side(step('exam-page-prev', l10n.examPagePrev, AppIcons.chevronLeft, steps.onPrevious)),
                  Expanded(
                    child: onList == null
                        ? const SizedBox.shrink()
                        : Center(
                            child: UButton.quiet(
                              key: const ValueKey('exam-list-open'),
                              focusNode: listFocus,
                              semanticLabel: roomy ? null : l10n.examQuestionList,
                              onPressed: onList,
                              icon: roomy ? AppIcons.list : null,
                              label: Text(
                                roomy ? l10n.examQuestionListCount(answered, questions.length) : '$answered/${questions.length}',
                                key: const ValueKey('exam-answered-count'),
                              ),
                            ),
                          ),
                  ),
                  if (steps.finish case final finish?)
                    side(finish)
                  else if (steps.paged)
                    side(step('exam-page-next', l10n.examPageNext, AppIcons.chevronRight, steps.onNext)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Every question by number: answered (tick) or not, marked (flag), on this page (heavy frame).
class _QuestionList extends StatelessWidget {
  const _QuestionList({required this.questions, required this.sections, required this.onQuestion, this.foldFocus, this.onFold});
  final List<ExamRoomQuestion> questions;
  final List<String?> sections;
  final ValueChanged<int> onQuestion;
  final FocusNode? foldFocus;

  /// Null: in a sheet, which closes by itself.
  final VoidCallback? onFold;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    Widget legend(Widget sign, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        sign,
        Flexible(child: Text(label, style: text.labelMedium)),
      ],
    );
    Widget frame({required bool heavy}) => SizedBox.square(
      dimension: AppIconSize.xs,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: heavy ? c.ink : c.lineStrong, width: heavy ? 3 : 1),
        ),
      ),
    );
    return SingleChildScrollView(
      key: const ValueKey('exam-list'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(l10n.examQuestionList, style: text.titleMedium)),
              ),
              if (onFold != null)
                UIconButton(
                  key: const ValueKey('exam-list-fold'),
                  focusNode: foldFocus,
                  icon: AppIcons.chevronRight,
                  size: AppIconSize.md,
                  compact: true,
                  tooltip: l10n.examQuestionListHide,
                  onPressed: onFold,
                ),
            ],
          ),
          Text(
            l10n.examAnswerProgress(questions.where((q) => q.answered).length, questions.length),
            style: text.bodyMedium?.copyWith(color: c.inkSoft),
          ),
          const SizedBox(height: 12),
          ExamQuestionTiles(
            numbers: [for (final (i, _) in questions.indexed) i],
            sections: sections,
            tile: (i) =>
                ExamQuestionTile(key: ValueKey('exam-list-item-$i'), number: i + 1, question: questions[i], onTap: () => onQuestion(i)),
          ),
          const SizedBox(height: 12),
          // Each number says its state itself.
          ExcludeSemantics(
            child: Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                legend(Icon(AppIcons.check, size: AppIconSize.xs, color: c.accent), l10n.examListAnswered),
                legend(frame(heavy: false), l10n.examListUnanswered),
                legend(Icon(AppIcons.flag, size: AppIconSize.xs, color: c.ink), l10n.examMarked),
                legend(frame(heavy: true), l10n.examListOnPage),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The [numbers] (indexes in the paper) of questions, side by side; under the headings of their parts when the paper has
/// any.
class ExamQuestionTiles extends StatelessWidget {
  const ExamQuestionTiles({super.key, required this.numbers, required this.sections, required this.tile});
  final List<int> numbers;

  /// As [ExamRoom.sections].
  final List<String?> sections;
  final Widget Function(int index) tile;

  @override
  Widget build(BuildContext context) {
    Widget tiles(Iterable<int> of) => Wrap(spacing: 8, runSpacing: 8, children: [for (final i in of) tile(i)]);
    if (sections.every((s) => s == null)) return tiles(numbers);
    final asked = numbers.toSet();
    final parts = [
      for (final run in sectionRuns(sections))
        if (run.indexes.where(asked.contains).toList() case final of when of.isNotEmpty) (title: run.title, of: of),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (n, part) in parts.indexed) ...[
          if (n > 0) const SizedBox(height: 16),
          if (part.title case final title?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(container: true, header: true, child: Text(title, style: Theme.of(context).textTheme.labelLarge)),
            ),
          tiles(part.of),
        ],
      ],
    );
  }
}

/// One question by number, with its state in signs and in words.
class ExamQuestionTile extends StatelessWidget {
  const ExamQuestionTile({super.key, required this.number, required this.question, required this.onTap});
  final int number;
  final ExamRoomQuestion question;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final q = question;
    return UTappable(
      onTap: onTap,
      semanticLabel: [
        l10n.actItemNo(number),
        q.answered ? l10n.examListAnswered : l10n.examListUnanswered,
        if (q.marked) l10n.examMarked,
        if (q.onPage) l10n.examListOnPage,
      ].join(', '),
      excludeChildSemantics: true,
      builder: (context, s) {
        final active = s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed);
        final target = context.ui.minTarget;
        return Container(
          constraints: BoxConstraints(minWidth: target, minHeight: target),
          // The frame's own width is taken off, so the numbers of this page do not stand out of line.
          padding: EdgeInsets.all(q.onPage ? 3 : 5),
          decoration: BoxDecoration(
            color: q.answered || active ? c.accentSoft : c.card,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: q.onPage ? c.ink : c.lineStrong, width: q.onPage ? 3 : 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$number', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: c.ink)),
              // The place of the signs is kept, so every number stands on the same line.
              SizedBox(
                height: 14,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (q.answered) Icon(AppIcons.check, size: 14, color: c.accent),
                    if (q.marked) Icon(AppIcons.flag, size: 14, color: c.ink),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A heading the focus can be put on (a page turned, a question picked from the list, the review). Tab does not stop
/// here; it goes on from here.
class ExamLanding extends StatelessWidget {
  const ExamLanding({super.key, required this.focus, required this.child});
  final FocusNode focus;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    header: true,
    child: Focus(focusNode: focus, child: child),
  );
}
