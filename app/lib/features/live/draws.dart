import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_models.dart';

int _int(Object? v, [int f = 0]) => v is num ? v.toInt() : f;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const <Object>[])) _map(e)];

class DrawUser {
  const DrawUser({required this.userId, required this.displayName, this.seatNo});
  factory DrawUser.fromJson(Map<String, dynamic> j) => DrawUser(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String? ?? '',
    seatNo: (j['seat_no'] as num?)?.toInt(),
  );
  final String userId;
  final String displayName;
  final int? seatNo;
}

class DrawGroup {
  const DrawGroup({required this.id, required this.name, this.members = const []});
  factory DrawGroup.fromJson(Map<String, dynamic> j) => DrawGroup(
    id: j['group_id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    members: [for (final m in _list(j['members'])) DrawUser.fromJson(m)],
  );
  final String id;
  final String name;
  final List<DrawUser> members;
}

/// `POST /courses/{cid}/draws` result and the `draw.result` event (T-INT-01/02; SDD §10.10).
class DrawResult {
  const DrawResult({
    required this.id,
    required this.scope,
    this.activityId,
    this.requested = 1,
    this.poolSize = 0,
    this.drawnAt = 0,
    this.users = const [],
    this.groups = const [],
    this.you = false,
  });

  factory DrawResult.fromJson(Map<String, dynamic> j) => DrawResult(
    id: j['draw_id'] as String? ?? '',
    scope: j['scope'] as String? ?? 'all',
    activityId: j['activity_id'] as String?,
    requested: _int(j['requested'], 1),
    poolSize: _int(j['pool_size']),
    drawnAt: _int(j['drawn_at']),
    users: [for (final u in _list(j['users'])) DrawUser.fromJson(u)],
    groups: [for (final g in _list(j['groups'])) DrawGroup.fromJson(g)],
    you: j['you'] == true,
  );

  final String id;
  final String scope;
  final String? activityId;
  final int requested;
  final int poolSize;
  final int drawnAt;
  final List<DrawUser> users;
  final List<DrawGroup> groups;

  /// The viewer was drawn (or is in a drawn group); only on the pushed event.
  final bool you;
}

class DrawsRepository {
  DrawsRepository(this._api);
  final ApiClient _api;

  /// [scope] `all` / `group` / `answered` (with [activityId]) / `option` (with [activityId] and [optionId], T-INT-03,
  /// or [otherItemId]: those who answered "Other" on that item, T-QST-13); [count] 1…10.
  Future<DrawResult> draw(
    String cid, {
    required String scope,
    required int count,
    String? activityId,
    String? optionId,
    String? otherItemId,
  }) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/draws',
      data: {'scope': scope, 'count': count, 'activity_id': ?activityId, 'option_id': ?optionId, 'other_item_id': ?otherItemId},
    );
    return DrawResult.fromJson(res.data!);
  });
}

final drawsRepositoryProvider = Provider<DrawsRepository>((ref) => DrawsRepository(ref.watch(apiClientProvider)));

/// Draw ids already revealed on this device (the staff who drew sees it from the POST, then the event).
final seenDrawsProvider = Provider.family<Set<String>, String>((ref, cid) => <String>{});

/// Courses where this device's own draw dialog is waiting for its POST: the pushed `draw.result` can arrive
/// first, and revealing it then would stack the reveal on top of the still-open dialog, which closing itself
/// with the response would then pop instead (the reveal "flashes"). The dialog's flow reveals it instead.
final ownDrawPendingProvider = Provider.family<ValueNotifier<bool>, String>((ref, cid) => ValueNotifier(false));

/// Most people one draw picks (POLICY.DRAW_COUNT_MAX).
const drawCountMax = 10;

/// T-INT-01/02: choose who to draw from and how many, draw, then reveal.
///
/// [options] are the choice options of the activity being played (with ids); non-empty enables the T-INT-03
/// "draw among those who picked option X" scope. [otherItems] are its single-choice items offering "Other"
/// (T-QST-13): "Other" is then one more choice to draw from.
Future<void> showDrawDialog(
  BuildContext context,
  WidgetRef ref,
  String courseId, {
  String? activityId,
  List<ActivityOption> options = const [],
  List<ActivityItem> otherItems = const [],
}) async {
  if (_drawDialogOpen) return;
  _drawDialogOpen = true;
  final DrawResult? result;
  try {
    result = await showUDialog<DrawResult>(
      context: context,
      builder: (context) => _DrawDialog(courseId: courseId, activityId: activityId, options: options, otherItems: otherItems),
    );
  } finally {
    _drawDialogOpen = false;
  }
  if (result == null || !context.mounted) return;
  // The pushed event may have beaten the response here and been revealed already.
  if (ref.read(seenDrawsProvider(courseId)).add(result.id)) await showDrawReveal(context, result);
}

class _DrawDialog extends ConsumerStatefulWidget {
  const _DrawDialog({required this.courseId, this.activityId, this.options = const [], this.otherItems = const []});
  final String courseId;
  final String? activityId;
  final List<ActivityOption> options;
  final List<ActivityItem> otherItems;

  @override
  ConsumerState<_DrawDialog> createState() => _DrawDialogState();
}

class _DrawDialogState extends ConsumerState<_DrawDialog> {
  String _scope = 'all';
  String? _optionId;
  int _count = 1;
  bool _busy = false;
  Object? _error;

  /// The choice value standing for "Other" on an item (option ids are UUIDs, so this never collides).
  static const _otherPrefix = 'other:';

  /// Options that exist on the server (have an id) and can therefore be drawn from, then "Other" per item.
  List<({String value, String label})> _pickable(AppLocalizations l10n) {
    final others = [
      for (final i in widget.otherItems)
        if (i.id != null) i.id!,
    ];
    return [
      for (final o in widget.options)
        if (o.id != null) (value: o.id!, label: o.label),
      for (var n = 0; n < others.length; n++)
        (
          value: '$_otherPrefix${others[n]}',
          // Several items with "Other" (a set): name the item.
          label: others.length > 1
              ? l10n.drawOtherOfItem(l10n.actItemNo(widget.otherItems.indexWhere((i) => i.id == others[n]) + 1))
              : l10n.liveOtherOption,
        ),
    ];
  }

  Future<void> _draw() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final pending = ref.read(ownDrawPendingProvider(widget.courseId))..value = true;
    try {
      final r = await ref
          .read(drawsRepositoryProvider)
          .draw(
            widget.courseId,
            scope: _scope,
            count: _count,
            activityId: _scope == 'answered' || _scope == 'option' ? widget.activityId : null,
            optionId: _scope == 'option' && !(_optionId?.startsWith(_otherPrefix) ?? false) ? _optionId : null,
            otherItemId: _scope == 'option' && (_optionId?.startsWith(_otherPrefix) ?? false)
                ? _optionId!.substring(_otherPrefix.length)
                : null,
          );
      if (mounted) Navigator.of(context).pop(r);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      pending.value = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pickable = _pickable(l10n);
    return UDialog(
      title: Text(l10n.drawTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Control label is chrome, not content: never selectable, never I-beam.
            SelectionContainer.disabled(child: Text(l10n.drawScope, style: Theme.of(context).textTheme.labelLarge)),
            const SizedBox(height: 8),
            USegmented<String>(
              key: const ValueKey('draw-scope'),
              expand: true,
              segments: [
                USegment(value: 'all', label: l10n.drawScopeAll),
                USegment(value: 'group', label: l10n.drawScopeGroup),
                if (widget.activityId != null) USegment(value: 'answered', label: l10n.drawScopeAnswered),
                if (widget.activityId != null && pickable.isNotEmpty) USegment(value: 'option', label: l10n.drawScopeOption),
              ],
              selected: _scope,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _scope = v;
                      if (_scope == 'option') _optionId ??= pickable.first.value;
                    }),
            ),
            if (_scope == 'option') ...[
              const SizedBox(height: 12),
              USelect<String>(
                key: const ValueKey('draw-option'),
                value: _optionId,
                label: l10n.drawOptionLabel,
                options: [for (final o in pickable) USelectOption(o.value, o.label)],
                onChanged: _busy ? null : (v) => setState(() => _optionId = v),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  // Stepper value is chrome, not content: never selectable, never I-beam.
                  child: SelectionContainer.disabled(
                    child: Text(
                      _scope == 'group' ? l10n.drawCountGroups(_count) : l10n.drawCountPeople(_count),
                      key: const ValueKey('draw-count'),
                    ),
                  ),
                ),
                UIconButton(
                  key: const ValueKey('draw-count-minus'),
                  onPressed: _busy || _count <= 1 ? null : () => setState(() => _count--),
                  tooltip: l10n.drawCountDecrease,
                  icon: AppIcons.minus,
                ),
                UIconButton(
                  key: const ValueKey('draw-count-plus'),
                  onPressed: _busy || _count >= drawCountMax ? null : () => setState(() => _count++),
                  tooltip: l10n.drawCountIncrease,
                  icon: AppIcons.plus,
                ),
              ],
            ),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('draw-go'), label: l10n.drawGo, busy: _busy, onPressed: _draw),
      ],
    );
  }
}

/// The card-flip reveal: one face-down card per drawn student / group, turned over one after another.
///
/// Only one reveal is ever on screen: a draw arriving while one is open replaces its cards (the newest
/// result is the one that matters) instead of stacking a second dialog on top.
Future<void> showDrawReveal(BuildContext context, DrawResult result) async {
  _shownDraw.value = result;
  if (_revealOpen) return;
  _revealOpen = true;
  try {
    await showUDialog<void>(
      context: context,
      builder: (context) => ValueListenableBuilder<DrawResult?>(
        valueListenable: _shownDraw,
        builder: (context, r, _) => DrawReveal(key: ValueKey(r!.id), result: r),
      ),
    );
  } finally {
    _revealOpen = false;
  }
}

final _shownDraw = ValueNotifier<DrawResult?>(null);
var _revealOpen = false;

/// The draw settings dialog is open (a double tap must not open a second one).
var _drawDialogOpen = false;

class DrawReveal extends StatefulWidget {
  const DrawReveal({super.key, required this.result});
  final DrawResult result;

  @override
  State<DrawReveal> createState() => _DrawRevealState();
}

class _DrawRevealState extends State<DrawReveal> with SingleTickerProviderStateMixin {
  static const _perCard = Duration(milliseconds: 600);

  /// D53: the whole reveal is capped at 1.5 s however many cards there are; the stagger and the
  /// flip compress proportionally instead of stretching the wait. Tapping the cards skips to the
  /// result at once.
  static const _maxTotal = Duration(milliseconds: 1500);
  late final int _cards = math.max(1, widget.result.groups.isNotEmpty ? widget.result.groups.length : widget.result.users.length);

  /// Uncapped timeline: 300 ms lead, cards start 360 ms apart, each flips in [_perCard].
  int get _naturalMs => 300 + (_cards - 1) * 360 + _perCard.inMilliseconds;
  int get _totalMs => math.min(_naturalMs, _maxTotal.inMilliseconds);
  double get _scale => _totalMs / _naturalMs;
  late final AnimationController _flip = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _totalMs),
  );
  var _started = false;

  /// With the system's reduce-motion setting on, the cards are dealt face up instead of flipped.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _flip.value = 1;
    } else {
      unawaited(_flip.forward());
    }
    // D53: a short buzz when this device was drawn, so the student notices without watching.
    // (No-op on platforms without haptics, such as desktop web.)
    if (widget.result.you) unawaited(HapticFeedback.mediumImpact());
  }

  /// Tap to skip: every card face up now.
  void _skip() {
    if (_flip.value < 1) _flip.value = 1;
  }

  @override
  void dispose() {
    _flip.dispose();
    super.dispose();
  }

  /// 0 (face down) … 1 (face up) for card [i] on the capped timeline (see [_maxTotal]).
  double _progress(int i) {
    final start = (300 + i * 360) * _scale;
    final t = (_flip.value * _totalMs - start) / (_perCard.inMilliseconds * _scale);
    return Curves.easeInOut.transform(t.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = widget.result;
    final faces = <({String title, String? subtitle})>[
      if (r.groups.isNotEmpty)
        for (final g in r.groups) (title: g.name, subtitle: g.members.map((m) => m.displayName).join(', '))
      else
        for (final u in r.users) (title: u.displayName, subtitle: u.seatNo == null ? null : l10n.drawSeat(u.seatNo!)),
    ];
    return UDialog(
      key: const ValueKey('draw-reveal'),
      title: Text(l10n.drawResultTitle),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (r.you)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    l10n.drawYou,
                    key: const ValueKey('draw-you'),
                    style: theme.textTheme.headlineSmall?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              // D53: tapping the cards skips the flip; the hint shows only while it runs.
              GestureDetector(
                key: const ValueKey('draw-skip'),
                behavior: HitTestBehavior.opaque,
                onTap: _skip,
                child: AnimatedBuilder(
                  animation: _flip,
                  builder: (context, _) {
                    final cards = Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (var i = 0; i < faces.length; i++)
                          _FlipCard(
                            key: ValueKey('draw-card-$i'),
                            progress: _progress(i),
                            title: faces[i].title,
                            subtitle: faces[i].subtitle,
                          ),
                      ],
                    );
                    // While the flip runs the cards are a tap-to-skip control: no text selection, pointer cursor.
                    // Face up, the names are the result and stay selectable like other content.
                    if (_flip.value >= 1) return cards;
                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      hitTestBehavior: HitTestBehavior.opaque,
                      child: SelectionContainer.disabled(child: cards),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              AnimatedBuilder(
                animation: _flip,
                builder: (context, _) => _flip.value < 1
                    ? Text(l10n.drawTapToReveal, key: const ValueKey('draw-tap-hint'), style: theme.textTheme.bodySmall)
                    : const SizedBox.shrink(),
              ),
              Text(l10n.drawPool(r.poolSize), style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
      actions: [
        UButton.quiet(key: const ValueKey('draw-close'), onPressed: () => Navigator.of(context).pop(), label: Text(l10n.liveCloseDialog)),
      ],
    );
  }
}

class _FlipCard extends StatelessWidget {
  const _FlipCard({super.key, required this.progress, required this.title, this.subtitle});
  final double progress;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final angle = progress * math.pi;
    final faceUp = angle > math.pi / 2;
    final card = Container(
      width: 132,
      height: 168,
      padding: const EdgeInsets.all(12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: faceUp ? scheme.primaryContainer : scheme.primary,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.appColors.line),
      ),
      child: faceUp
          // The front is mirrored back so its text reads normally.
          ? Transform(
              alignment: Alignment.center,
              transform: Matrix4.rotationY(math.pi),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(color: scheme.onPrimaryContainer),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
                    ),
                  ],
                ],
              ),
            )
          : Icon(AppIcons.circleQuestionMark, size: 48, color: scheme.onPrimary),
    );
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..rotateY(angle),
      child: card,
    );
  }
}

/// Reveals every `draw.result` of the course to whoever is watching (students see "you" when drawn).
class DrawListener extends ConsumerWidget {
  const DrawListener({super.key, required this.courseId, required this.child});
  final String courseId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<LiveDraw?>(liveProvider(courseId).select((s) => s.lastDraw), (prev, next) {
      if (next == null || next.serial == prev?.serial) return;
      // Our own draw: its dialog reveals the result once the response is in (and marks it seen).
      if (ref.read(ownDrawPendingProvider(courseId)).value) return;
      final seen = ref.read(seenDrawsProvider(courseId));
      if (!seen.add(next.drawId)) return;
      showDrawReveal(context, DrawResult.fromJson(next.data));
    });
    return child;
  }
}
