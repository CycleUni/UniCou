import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/widgets/decode_size.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../live/quick_key_picker.dart';
import 'slides_repository.dart';

/// A deck on the projector (SDD §22.51.3): the page, full size, and under it one row of large buttons. Ask a
/// single-choice, multiple-choice or short-answer question on this page with one press; while it is open the row
/// becomes answered count, stop, results. Arrow keys and a clicker turn the pages. Staff only.
class SlidePresenterPage extends ConsumerStatefulWidget {
  const SlidePresenterPage({super.key, required this.courseId, required this.deckId});
  final String courseId;
  final String deckId;

  @override
  ConsumerState<SlidePresenterPage> createState() => _SlidePresenterPageState();
}

class _SlidePresenterPageState extends ConsumerState<SlidePresenterPage> {
  SlideDeck? _deck;
  Object? _loadError;
  Object? _error;
  Object? _imageError;
  int _page = 1;
  final Map<int, Uint8List> _images = {};
  final Set<int> _fetching = {};

  /// Page → the activity last asked on it.
  final Map<int, String> _questions = {};
  Activity? _activity;

  /// Busy per action (`ask`, `reveal`), never one lock: stopping must unlock page turns at once.
  final Set<String> _busy = {};

  /// One key per attempt: a retry after a lost reply does not open a second question.
  String? _askKey;

  String get _cid => widget.courseId;
  SlidesRepository get _repo => ref.read(slidesRepositoryProvider);
  ActivitiesRepository get _activities => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.get(_cid, widget.deckId);
      if (!mounted) return;
      setState(() {
        _deck = d;
        _loadError = null;
        _questions.addAll(d.questions);
      });
      _show(_page);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  void _show(int page) {
    final deck = _deck;
    if (deck == null || page < 1 || page > deck.pageCount) return;
    setState(() {
      _page = page;
      _error = null;
      _imageError = null;
      _askKey = null;
    });
    // The neighbours too, so turning a page is immediate.
    for (final p in [page, page + 1, page - 1]) {
      unawaited(_fetch(p));
    }
    unawaited(_loadActivity());
  }

  Future<void> _fetch(int page) async {
    if (page < 1 || page > (_deck?.pageCount ?? 0) || _images.containsKey(page) || !_fetching.add(page)) return;
    final files = ref.read(uploadRepositoryProvider);
    try {
      Uint8List bytes;
      try {
        bytes = await files.fetchUrl(_deck!.urls[page - 1]);
      } on Object {
        // The signed URLs last five minutes, a lecture lasts longer.
        final fresh = await _repo.get(_cid, widget.deckId);
        _deck = fresh;
        bytes = await files.fetchUrl(fresh.urls[page - 1]);
      }
      if (mounted) setState(() => _images[page] = bytes);
    } on Object catch (e) {
      if (mounted && page == _page) setState(() => _imageError = e);
    } finally {
      _fetching.remove(page);
    }
  }

  Future<void> _loadActivity() async {
    final id = _questions[_page];
    if (id == null) return;
    try {
      final a = await _activities.get(id);
      if (mounted && _questions[_page] == id) setState(() => _activity = a);
    } on Object {
      // Deleted from the question bank: the page simply has no question any more.
      if (mounted) setState(() => _questions.removeWhere((_, v) => v == id));
    }
  }

  Future<void> _run(Future<void> Function() action, {String name = 'slides'}) async {
    if (_busy.contains(name)) return;
    setState(() {
      _busy.add(name);
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
  }

  Future<void> _ask(String type) => _run(name: 'ask', () async {
    final page = _page;
    final a = await _repo.ask(_cid, widget.deckId, page, type, idempotencyKey: _askKey ??= const Uuid().v7());
    if (!mounted) return;
    setState(() {
      _askKey = null;
      _questions[page] = a.id;
      _activity = a;
    });
  });

  void _stop(String aid) {
    // Non-blocking stop, no navigation: the pending settlement registers and the phase flips to
    // closing in the same frame, so page turns (and asking the next question) unlock at once
    // while settlement finishes behind it; a failure shows a settlement-failed state with a retry below.
    unawaited(
      ref
          .read(liveProvider(_cid).notifier)
          .stopEntity(kind: 'activity', id: aid, title: _activity?.title ?? '', closeCall: () => _activities.close(aid)),
    );
    unawaited(_loadActivity());
  }

  Future<void> _reveal(Activity a) async {
    final item = a.item;
    List<String>? key;
    if (a.isQuick && (item?.isChoice ?? false) && !(item?.hasKey ?? false)) {
      key = await showQuickKeyPicker(
        context,
        multi: item!.type == 'multi',
        confirmLabel: AppLocalizations.of(context).liveRevealConfirm,
        offerSkip: false,
      );
      if (key == null || !mounted) return;
    }
    await _run(name: 'reveal', () async {
      await _activities.patchLive(a.id, revealed: true, correct: key);
      await _loadActivity();
    });
  }

  Future<void> _results(String aid) async {
    await context.push('/courses/$_cid/live/$aid/projector');
    if (mounted) await _loadActivity();
  }

  @override
  Widget build(BuildContext context) {
    // Settling ends with the activity leaving the live state: the result is then read from the server.
    ref.listen<LiveActivity?>(liveProvider(_cid).select((s) => s.activities[_questions[_page]]), (prev, next) {
      if (prev != null && (next == null || prev.phase != next.phase)) unawaited(_loadActivity());
    });
    return ProjectorMode(child: Builder(builder: _build));
  }

  Widget _build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final deck = _deck;
    final image = _images[_page];
    final failed = _loadError ?? _imageError;
    return ProjectorShell(
      courseId: _cid,
      title: deck?.title,
      onStep: deck == null ? null : (d) => _show(_page + d),
      empty: failed != null
          ? ErrorView(error: failed, describe: ErrorCodeMapper.describe, onRetry: _loadError != null ? _load : () => _show(_page))
          : image == null
          ? const ULoading()
          : null,
      bottom: deck == null ? null : _controls(context, l10n, deck),
      child: image == null
          ? const SizedBox.shrink()
          : Image.memory(
              image,
              key: ValueKey('slide-image-$_page'),
              cacheWidth: decodePixels(context, MediaQuery.sizeOf(context).width),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              semanticLabel: l10n.slidesPageOf(_page, deck?.pageCount ?? 0),
              errorBuilder: (_, _, _) => ProjectorEmpty(text: l10n.slidesBadPage),
            ),
    );
  }

  Widget _controls(BuildContext context, AppLocalizations l10n, SlideDeck deck) {
    final aid = _questions[_page];
    final a = _activity?.id == aid ? _activity : null;
    final live = aid == null ? null : ref.watch(liveProvider(_cid).select((s) => s.activities[aid]));
    final phase = live?.phase ?? a?.status;
    final revealed = live?.revealed ?? a?.revealed ?? false;
    final open = phase == 'open';
    final answered = live?.answeredCount;
    final settlement = aid == null ? null : ref.watch(liveProvider(_cid).select((s) => s.settlementFor('activity', aid)));
    // Page turns are never busy-locked; ask / reveal lock only themselves.
    Widget button(String id, String label, VoidCallback? onPressed, {IconData? icon, bool primary = false, String? busyKey}) => UButton(
      key: ValueKey('slides-$id'),
      variant: primary ? UButtonVariant.primary : UButtonVariant.secondary,
      icon: icon,
      label: Text(label),
      onPressed: busyKey != null && _busy.contains(busyKey) ? null : onPressed,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ErrorBanner(error: _error),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            button('prev', l10n.slidesPrev, _page > 1 ? () => _show(_page - 1) : null, icon: AppIcons.chevronLeft),
            // Chrome control-row labels: never selectable, never I-beam.
            SelectionContainer.disabled(
              child: Text(
                l10n.slidesPageOf(_page, deck.pageCount),
                key: const ValueKey('slides-page-number'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            button('next', l10n.slidesNext, _page < deck.pageCount ? () => _show(_page + 1) : null, icon: AppIcons.chevronRight),
            const SizedBox(width: 24),
            if (a != null && answered != null)
              SelectionContainer.disabled(
                child: Text(
                  l10n.liveAnsweredCount(answered),
                  key: const ValueKey('slides-answered'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            if (a != null && open) button('stop', l10n.liveStop, () => _stop(a.id), icon: AppIcons.square, primary: true),
            if (settlement != null && !settlement.failed)
              Text(l10n.actStatusSettling, key: const ValueKey('slides-settling'), style: Theme.of(context).textTheme.titleLarge),
            if (settlement?.failed == true) ...[
              Text(l10n.actStatusSettleFailed, key: const ValueKey('slides-settle-failed'), style: Theme.of(context).textTheme.titleLarge),
              button(
                'retry-settle',
                l10n.retry,
                () => unawaited(ref.read(liveProvider(_cid).notifier).retrySettlement(aid!, title: a?.title ?? '')),
                icon: AppIcons.refreshCw,
              ),
            ],
            if (a != null && phase == 'closed' && !revealed && a.items.any((i) => i.canReveal))
              button('reveal', l10n.remoteReveal, () => _reveal(a), icon: AppIcons.eye, busyKey: 'reveal'),
            if (a != null) button('results', l10n.slidesResults, () => _results(a.id)),
            if (!open) ...[
              button('ask-single', l10n.slidesAskSingle, () => _ask('single'), primary: a == null, busyKey: 'ask'),
              button('ask-multi', l10n.slidesAskMulti, () => _ask('multi'), busyKey: 'ask'),
              button('ask-text', l10n.slidesAskText, () => _ask('text'), busyKey: 'ask'),
            ],
          ],
        ),
      ],
    );
  }
}
