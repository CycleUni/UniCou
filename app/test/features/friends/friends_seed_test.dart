import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/features/friends/friends_repository.dart';

void main() {
  test('the friends seed is dropped when the account changes or signs out', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final auth = c.read(authStateProvider.notifier);
    auth.set(const SignedIn(userId: 'u1', role: GlobalRole.student, displayName: 'A'));
    c.listen(friendsSeedProvider, (_, _) {});
    c.read(friendsSeedProvider.notifier).offer(const FriendsState(incomingCount: 3));
    expect(c.read(friendsSeedProvider), isNotNull);

    auth.set(const SignedOut());
    expect(c.read(friendsSeedProvider), isNull);

    auth.set(const SignedIn(userId: 'u2', role: GlobalRole.student, displayName: 'B'));
    c.read(friendsSeedProvider.notifier).offer(const FriendsState());
    auth.set(const SignedIn(userId: 'u3', role: GlobalRole.student, displayName: 'C'));
    expect(c.read(friendsSeedProvider), isNull);
  });
}
