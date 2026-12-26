import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/shared/widgets/person_photo.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

/// Answers every request with one PNG pixel, or 404.
class _Pictures extends Fake implements HttpClient {
  _Pictures({this.found = true});
  final bool found;
  final asked = <String>[];

  @override
  set autoUncompress(bool _) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    asked.add('$url');
    return _Request(found);
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.found);
  final bool found;

  @override
  HttpHeaders get headers => _Headers();

  @override
  Future<HttpClientResponse> close() async => _Response(found);
}

class _Headers extends Fake implements HttpHeaders {}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.found);
  final bool found;
  static final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

  @override
  int get statusCode => found ? 200 : 404;

  @override
  int get contentLength => _png.length;

  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  Future<E> drain<E>([E? futureValue]) async => futureValue as E;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(_png).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

void main() {
  const mine = 'https://lh3.googleusercontent.com/a/me=s96-c';
  const theirs = 'https://lh3.googleusercontent.com/a/friend=s96-c';

  /// Runs [body] with [client] behind every NetworkImage. Reset inside the test: the binding checks the debug variables at its end.
  Future<void> withPictures(_Pictures client, Future<void> Function() body) async {
    imageCache.clear();
    imageCache.clearLiveImages();
    debugNetworkImageHttpClientProvider = () => client;
    try {
      await body();
    } finally {
      debugNetworkImageHttpClientProvider = null;
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  Widget photo(String? url) => MaterialApp(
    home: Center(
      child: PersonPhoto(url: url, size: 40, initial: const Text('A')),
    ),
  );

  testWidgets('the picture takes the place of the initial once it has loaded', (tester) async {
    await withPictures(_Pictures(), () async {
      await tester.pumpWidget(photo(mine));
      expect(find.text('A'), findsOneWidget);
      await settle(tester);
      expect(find.text('A'), findsNothing);
      expect(tester.getSize(find.byType(ClipOval)), const Size.square(40));
    });
  });

  testWidgets('a picture that cannot be loaded, or none, leaves the initial', (tester) async {
    final client = _Pictures(found: false);
    await withPictures(client, () async {
      await tester.pumpWidget(photo(mine));
      await settle(tester);
      expect(client.asked, [mine]);
      expect(find.text('A'), findsOneWidget);
      await tester.pumpWidget(photo(null));
      expect(find.text('A'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });
  });

  testWidgets('the account button, my own chip and a friend show their pictures', (tester) async {
    await withPictures(_Pictures(), () async {
      final api = await signedInApi({
        ...courseRoutes(),
        'GET /me': (o) async => json({...meJson(), 'avatar_url': mine}),
        'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': <Object>[]}),
        'GET /me/friends': (o) async => json({
          'friends': [
            {'user_id': 'f1', 'display_name': '林同學', 'avatar_url': theirs, 'since': 0},
            {'user_id': 'f2', 'display_name': '陳同學', 'avatar_url': null, 'since': 0},
          ],
          'incoming': <Object>[],
          'outgoing': <Object>[],
        }),
      });
      await bootApp(
        tester,
        api,
        location: '/timetable',
        size: const Size(1280, 900),
        extra: [clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 23, 2, 30))],
      );
      String? urlIn(String key) =>
          tester.widget<PersonPhoto>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(PersonPhoto))).url;
      expect(urlIn('user-menu'), mine);
      expect(urlIn('friend-chip-me'), mine);
      expect(urlIn('friend-chip-f1'), theirs);
      expect(urlIn('friend-chip-f2'), isNull);
    });
  });

  testWidgets('the account page shows my picture, and its icon when there is none', (tester) async {
    for (final url in [mine, null]) {
      final client = _Pictures();
      await withPictures(client, () async {
        final api = await signedInApi({
          ...courseRoutes(),
          'GET /me': (o) async => json({...meJson(), 'avatar_url': url}),
          'POST /me/sync': (o) async => json({...meJson(), 'avatar_url': url}),
        });
        await bootApp(tester, api, location: '/me');
        await settle(tester);
        final menu = find.byKey(const ValueKey('account-menu'));
        Finder inMenu(Finder f) => find.descendant(of: menu, matching: f);
        expect(inMenu(find.byType(ClipOval)), url == null ? findsNothing : findsOneWidget);
        expect(inMenu(find.byIcon(AppIcons.circleUser)), url == null ? findsOneWidget : findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  test('changing another setting keeps the picture', () {
    final me = SignedIn.fromJson({...meJson(), 'avatar_url': mine});
    expect(me.copyWith(attendanceShowOnHome: false).avatarUrl, mine);
  });
}
