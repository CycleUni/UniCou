import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/env.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_base.dart';
import '../../core/realtime/live_controller.dart' show liveConnectorProvider;
import '../../core/realtime/live_socket.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/submitted_receipt.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../live/option_tile.dart';
import '../live/vote_bars.dart';
import 'guest_claim.dart';
import 'guest_repository.dart';
import 'guest_store.dart';

/// How long between asks for the next question, by how long the guest has waited (SDD: guests, request count).
Duration? guestPollDelay(Duration waited) {
  if (waited >= const Duration(hours: 1)) return null;
  if (waited < const Duration(minutes: 2)) return const Duration(seconds: 10);
  return waited < const Duration(minutes: 5) ? const Duration(seconds: 20) : const Duration(seconds: 30);
}

/// Answering without an account (`/guest?code=`): code and nickname, then the question the teacher let guests into, the
/// receipt, the result once revealed, and on to the class's next one.
class GuestPage extends ConsumerStatefulWidget {
  const GuestPage({super.key, this.code});

  /// From the projected link / QR.
  final String? code;

  @override
  ConsumerState<GuestPage> createState() => _GuestPageState();
}

class _GuestPageState extends ConsumerState<GuestPage> {
  late final _code = TextEditingController(text: widget.code?.toUpperCase() ?? '');
  final _nickname = TextEditingController();
  final _text = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  Object? _error;
  GuestRecord? _record;
  GuestView? _view;
  final _chosen = <String>{};

  /// The answer on screen was edited since it was read (a read must not put the sent one back over it).
  bool _edited = false;

  /// One key per answer, kept for its retries.
  String? _key;

  LiveSocket? _socket;
  StreamSubscription<LiveEnvelope>? _events;
  late final _gate = ReloadGate(_refresh);
  Timer? _poll;
  DateTime? _waitingSince;
  late final AppLifecycleListener _lifecycle;
  final _random = Random();

  GuestRepository get _repo => ref.read(guestRepositoryProvider);
  GuestStore get _store => ref.read(guestStoreProvider);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _poll?.cancel();
        _poll = null;
      },
      onShow: () {
        _waitingSince = null;
        if (_record != null) unawaited(_gate.now());
        _socket?.resume();
      },
    );
    unawaited(_resume());
  }

  /// A reload, or the link again: the question this device already joined.
  Future<void> _resume() async {
    final held = await _store.read();
    if (!mounted) return;
    final code = widget.code?.toUpperCase();
    final record = held.where((r) => code == null || r.code == code).lastOrNull;
    if (record == null) return setState(() => _loading = false);
    await _open(record);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _poll?.cancel();
    _gate.dispose();
    _disconnect();
    _code.dispose();
    _nickname.dispose();
    _text.dispose();
    super.dispose();
  }

  void _disconnect() {
    _socket?.degraded.removeListener(_schedule);
    _socket?.status.removeListener(_schedule);
    unawaited(_events?.cancel());
    unawaited(_socket?.dispose());
    _events = null;
    _socket = null;
  }

  Future<void> _open(GuestRecord record) async {
    _disconnect();
    _poll?.cancel();
    _poll = null;
    setState(() {
      _record = record;
      _view = null;
      _error = null;
      _loading = true;
      _chosen.clear();
      _text.clear();
      _edited = false;
      _key = null;
      _waitingSince = null;
    });
    final socket = _socket = LiveSocket(
      uri: guestSocketUri(Env.apiBase, Uri.base, record.activityId),
      connector: ref.read(liveConnectorProvider),
      fetchProtocols: () => _repo.ticket(record.activityId, record.token),
    );
    _events = socket.events.listen((_) => _gate.poke());
    // It can go down while the guest is still choosing, when nothing else looks.
    socket.degraded.addListener(_schedule);
    socket.status.addListener(_schedule);
    await _gate.now();
    if (mounted && identical(_socket, socket) && _record != null) socket.start();
  }

  Future<void> _refresh() async {
    final record = _record;
    if (record == null) return;
    try {
      final view = await _repo.view(record.activityId, record.token);
      if (!mounted || _record != record) return;
      setState(() {
        _view = view;
        _loading = false;
        _error = null;
        if (!_edited) _fill(view);
      });
    } on AppError catch (e) {
      if (!mounted || _record != record) return;
      if (e.code == 'public.errGuestInvalid') {
        await _store.drop([record.token]);
        if (!mounted) return;
        _disconnect();
        setState(() {
          _record = null;
          _view = null;
          _loading = false;
          _error = e;
        });
        return;
      }
      setState(() {
        _loading = false;
        // Not open yet, or guests are no longer let in: wait for what comes next.
        if (e.code == 'common.errNotFound' || e.code == 'public.errCodeInvalid') {
          _view = null;
          _error = null;
        } else {
          _error = e;
        }
      });
    }
    _schedule();
  }

  void _fill(GuestView view) {
    final sent = view.mine.results.firstOrNull?.answer;
    _chosen
      ..clear()
      ..addAll(sent?.options ?? const []);
    _text.text = sent?.text ?? '';
  }

  /// Nothing to do here until the teacher does something.
  bool get _waiting {
    final v = _view;
    if (v == null) return true;
    return v.activity.status != 'open' || v.activity.revealed || (v.mine.results.isNotEmpty && !v.activity.allowRevise);
  }

  /// The socket says what happens to this question; the next one is asked for, and so is this one while the socket is down.
  void _schedule() {
    final socket = _socket;
    final down = socket == null || socket.degraded.value || socket.status.value == LiveStatus.closed;
    if (_record == null || (!_waiting && !down)) {
      _poll?.cancel();
      _poll = null;
      _waitingSince = null;
      return;
    }
    if (_poll?.isActive ?? false) return;
    final now = DateTime.now();
    final delay = guestPollDelay(now.difference(_waitingSince ??= now));
    if (delay == null) return;
    // Spread a hall's asks: the same answer closed for everybody at once.
    _poll = Timer(delay * (0.8 + _random.nextDouble() * 0.4), () => unawaited(_tick(down)));
  }

  Future<void> _tick(bool down) async {
    final record = _record;
    if (record == null || !mounted) return;
    try {
      final next = _waiting ? await _repo.next(record.token) : null;
      if (!mounted || _record != record) return;
      if (next != null) {
        final held = (await _store.read()).where((r) => r.activityId == next.activityId).lastOrNull;
        final joined = await _repo.join(next.code, nickname: record.nickname, token: held?.token);
        final followed = await _store.add(joined.token, joined.activityId, next.code, nickname: record.nickname);
        if (mounted) await _open(followed);
        return;
      }
      if (down) await _gate.now();
    } on Object {
      // Offline or throttled: the next tick asks again.
    }
    _poll = null;
    if (mounted) _schedule();
  }

  Future<void> _join() async {
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final held = (await _store.read()).where((r) => r.code == code).lastOrNull;
      final nickname = _nickname.text.trim();
      final joined = await _repo.join(code, nickname: nickname, token: held?.token);
      final record = await _store.add(joined.token, joined.activityId, code, nickname: nickname);
      if (mounted) await _open(record);
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(ActivityItem item) async {
    final record = _record;
    final itemId = item.id;
    if (record == null || itemId == null || _busy) return;
    final answer = item.isChoice ? Answer(options: _chosen.toList()) : Answer(text: _text.text.trim());
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.answer(record.activityId, record.token, itemId: itemId, answer: answer, key: _key ??= const Uuid().v7());
      _edited = false;
      _key = null;
      if (mounted) await _gate.now();
    } on AppError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _edited = true;
    _key = null;
  });

  /// Claimed: a spent token asks for nothing more here. One whose question still runs stays, and so does its page.
  Future<void> _claimed() async {
    final record = _record;
    // A code typed or scanned here is still to be joined.
    if (record == null ? widget.code != null : (await _store.read()).any((r) => r.token == record.token)) return;
    if (mounted) context.go(Routes.home);
  }

  Future<void> _signIn() async {
    await _store.intendClaim();
    if (mounted) context.go('${Routes.login}?from=${Uri.encodeComponent(Routes.guest)}');
  }

  List<Widget> _form(AppLocalizations l10n) => [
    UTextField(
      key: const ValueKey('guest-code'),
      controller: _code,
      label: l10n.guestCode,
      textCapitalization: TextCapitalization.characters,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: 6,
      showCounter: false,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]'))],
      autofocus: widget.code == null,
      textInputAction: TextInputAction.next,
    ),
    const SizedBox(height: 12),
    UTextField(
      key: const ValueKey('guest-nickname'),
      controller: _nickname,
      label: l10n.guestNickname,
      maxLength: 30,
      showCounter: false,
      onSubmitted: (_) => _join(),
    ),
    const SizedBox(height: 16),
    UButton(key: const ValueKey('guest-join'), busy: _busy, onPressed: _join, label: Text(l10n.guestJoin)),
  ];

  List<Widget> _question(AppLocalizations l10n, GuestView view) {
    final a = view.activity;
    final item = a.items.firstOrNull;
    if (item == null) return [_waitingText(l10n)];
    final sent = view.mine.results.isNotEmpty;
    final open = a.status == 'open';
    final editable = open && (!sent || (a.allowRevise && !a.revealed));
    final stats = view.stats?.item(item.id);
    final filled = item.isChoice ? _chosen.isNotEmpty : _text.text.trim().isNotEmpty;
    final correct = view.mine.results.firstOrNull?.isCorrect;
    return [
      if (sent) ...[
        SubmittedReceipt(title: a.revealed && correct != null ? (correct ? l10n.guestRight : l10n.guestWrong) : l10n.liveAnsweredNote),
        const SizedBox(height: 16),
      ] else if (!open) ...[
        Text(l10n.liveEnded, key: const ValueKey('guest-ended'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
      ],
      MathText(item.prompt, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      // Revealed: the votes say the options, the key and the own choice.
      if (item.isChoice && stats != null)
        VoteBars(
          options: item.options,
          counts: stats.optionCounts,
          answered: stats.answeredCount,
          showCorrect: true,
          mine: view.mine.results.firstOrNull?.answer.options.toSet() ?? const {},
        )
      else if (item.isChoice)
        for (final (i, o) in item.options.indexed)
          OptionTile(
            key: ValueKey('guest-option-${o.id}'),
            caption: _caption(o.label, i),
            option: o,
            multi: item.type == 'multi',
            selected: _chosen.contains(o.id),
            showCorrect: a.revealed,
            onTap: editable && o.id != null
                ? () => _change(() {
                    if (item.type != 'multi') _chosen.clear();
                    if (!_chosen.remove(o.id)) _chosen.add(o.id!);
                  })
                : null,
          )
      else
        UTextField(
          key: const ValueKey('guest-text'),
          controller: _text,
          readOnly: !editable,
          maxLength: item.maxChars,
          minLines: 2,
          maxLines: 6,
          onChanged: (_) => _change(() {}),
        ),
      if (editable) ...[
        const SizedBox(height: 16),
        UButton(
          key: const ValueKey('guest-send'),
          busy: _busy,
          onPressed: filled && (!sent || _edited) ? () => _send(item) : null,
          label: Text(sent ? l10n.liveSubmitRevision : l10n.liveSubmit),
        ),
      ],
    ];
  }

  String _caption(String label, int i) {
    final letter = String.fromCharCode(65 + i);
    final text = optionText(label, i);
    return text == null || text.isEmpty ? letter : '$letter. $text';
  }

  Widget _waitingText(AppLocalizations l10n) => Text(
    l10n.guestWaiting,
    key: const ValueKey('guest-waiting'),
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.titleMedium,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final signedOut = ref.watch(authStateProvider) is SignedOut;
    final view = _view;
    final record = _record;
    final error = _error;
    return UPage(
      title: Text(l10n.guestTitle),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GuestClaimNotice(onClaimed: _claimed),
                if (error != null && ErrorBanner.shows(error)) ...[ErrorBanner(error: error), const SizedBox(height: 12)],
                if (error is AppError && error.fields.isNotEmpty)
                  for (final f in error.fields.values)
                    Text(ErrorCodeMapper.field(l10n, f), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                if (_loading)
                  const ULoading()
                else if (record == null)
                  ..._form(l10n)
                else if (view == null)
                  _waitingText(l10n)
                else
                  ..._question(l10n, view),
                if (signedOut && record != null && (view?.mine.results.isNotEmpty ?? false)) ...[
                  const SizedBox(height: 24),
                  Align(
                    child: UButton.quiet(
                      key: const ValueKey('guest-sign-in'),
                      icon: AppIcons.logIn,
                      onPressed: _signIn,
                      label: Text(l10n.guestSignInToKeep),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
