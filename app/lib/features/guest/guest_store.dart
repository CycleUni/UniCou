import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_store.dart';
import '../../core/time/clock.dart';

/// How long the server keeps an unclaimed guest (POLICY.GUEST_RETENTION).
const guestKept = Duration(days: 7);

/// The most tokens one claim takes (POLICY.GUEST_CLAIM_MAX).
const guestClaimMax = 50;

/// One question joined as a guest on this device; [token] is the only proof that the answer is this person's.
class GuestRecord {
  const GuestRecord({required this.token, required this.activityId, required this.code, required this.at, this.nickname = ''});

  factory GuestRecord.fromJson(Map<String, dynamic> j) => GuestRecord(
    token: j['t'] as String,
    activityId: j['a'] as String,
    code: j['c'] as String,
    at: j['at'] as int,
    nickname: j['n'] as String? ?? '',
  );

  final String token;
  final String activityId;
  final String code;

  /// Typed once; the next question of the class is joined with it again.
  final String nickname;

  /// Local ms when it was joined.
  final int at;

  Map<String, Object> toJson() => {'t': token, 'a': activityId, 'c': code, 'at': at, 'n': nickname};
}

const _records = StoreKey.global('guest.records');
const _claim = StoreKey.global('guest.claim');

/// How long "sign in to keep this" stays meant: the next person on a shared device is asked instead.
const _claimIntent = Duration(minutes: 30);

/// What this device holds of its guests, newest last; it survives signing in (that is when it is claimed).
class GuestStore {
  const GuestStore(this._store, this._now);

  final LocalStore _store;
  final DateTime Function() _now;

  Future<List<GuestRecord>> read() async {
    final raw = await _store.getString(_records);
    if (raw == null) return const [];
    try {
      final since = _now().subtract(guestKept).millisecondsSinceEpoch;
      return [
        for (final j in jsonDecode(raw) as List<dynamic>)
          if (GuestRecord.fromJson(j as Map<String, dynamic>) case final r when r.at > since) r,
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> _write(List<GuestRecord> records) => records.isEmpty
      ? _store.remove(_records)
      : _store.setString(
          _records,
          jsonEncode([for (final r in records.skip(records.length > guestClaimMax ? records.length - guestClaimMax : 0)) r.toJson()]),
        );

  Future<GuestRecord> add(String token, String activityId, String code, {String nickname = ''}) async {
    final all = await read();
    final record = GuestRecord(token: token, activityId: activityId, code: code, at: _now().millisecondsSinceEpoch, nickname: nickname);
    await _write([
      for (final r in all)
        if (r.activityId != activityId) r,
      record,
    ]);
    return record;
  }

  Future<void> drop(Iterable<String> tokens) async {
    final gone = tokens.toSet();
    await _write([
      for (final r in await read())
        if (!gone.contains(r.token)) r,
    ]);
  }

  Future<void> intendClaim() => _store.setString(_claim, '${_now().millisecondsSinceEpoch}');

  Future<bool> claimIntended() async {
    final at = int.tryParse(await _store.getString(_claim) ?? '');
    return at != null && _now().millisecondsSinceEpoch - at < _claimIntent.inMilliseconds;
  }

  Future<void> claimDone() => _store.remove(_claim);
}

final guestStoreProvider = Provider<GuestStore>((ref) => GuestStore(ref.watch(localStoreProvider), ref.watch(clockProvider)));
