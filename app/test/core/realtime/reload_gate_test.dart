import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/reload_gate.dart';

void main() {
  void run(
    void Function(FakeAsync async, ReloadGate gate, List<Duration> reads) body, {
    Duration takes = const Duration(milliseconds: 100),
  }) => fakeAsync((async) {
    final reads = <Duration>[];
    final gate = ReloadGate(() {
      reads.add(async.elapsed);
      return Future<void>.delayed(takes);
    });
    body(async, gate, reads);
    gate.dispose();
    async.elapse(const Duration(minutes: 1));
    expect(async.pendingTimers, isEmpty);
  });

  test('a class answering for 30 seconds is about ten reads, the first at once', () {
    run((async, gate, reads) {
      for (var i = 0; i < 60; i++) {
        gate.poke();
        async.elapse(const Duration(milliseconds: 500));
      }
      expect(reads.first, Duration.zero);
      expect(reads.length, inInclusiveRange(8, 11));
    });
  });

  test('the last change is always read, and then nothing more is', () {
    run((async, gate, reads) {
      gate.poke();
      async.elapse(const Duration(milliseconds: 50)); // the first read is still on its way
      gate.poke();
      async.elapse(const Duration(seconds: 10));
      expect(reads, hasLength(2));
      async.elapse(const Duration(minutes: 5));
      expect(reads, hasLength(2));
    });
  });

  test('now does not wait for the gap, and during a read is one more after it', () {
    run((async, gate, reads) {
      gate.poke();
      async.elapse(const Duration(milliseconds: 500));
      unawaited(gate.now());
      expect(reads, hasLength(2));
      unawaited(gate.now());
      unawaited(gate.now());
      async.elapse(const Duration(milliseconds: 250));
      expect(reads, hasLength(3));
    });
  });

  test('nothing is read after dispose', () {
    run((async, gate, reads) {
      gate
        ..poke()
        ..poke()
        ..dispose();
      async.elapse(const Duration(seconds: 10));
      expect(reads, hasLength(1));
    });
  });
}
