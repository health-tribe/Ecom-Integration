import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_hub_page.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';

class _StubDiscoverNotifier extends DiscoverChallengesNotifier {
  _StubDiscoverNotifier(DiscoverChallengesState initial) : super(null) {
    state = initial;
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('ht_hub_unified_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ChallengeHubPage unified Figma layout', () {
    testWidgets('KLIK your meals omits top-right plus icon and shows Hold + Figma copy', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const mealChallenge = DiscoverChallenge(
        id: 'challenge_snap_meal',
        title: 'Snap your Meal',
        description: 'Daily snaps.',
        category: 'Nutrition',
        tags: ['KLIK'],
        participantCount: 20,
        duration: '30 Days',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoverChallengesProvider.overrideWith(
              (ref) => _StubDiscoverNotifier(
                const DiscoverChallengesState(allChallenges: [mealChallenge]),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ChallengeHubPage(challenge: mealChallenge),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Hub renders the challenge's own title/description (commit 62dfb5f).
      expect(find.text('Snap your Meal'), findsOneWidget);
      expect(find.text('Daily snaps.'), findsOneWidget);
      expect(find.text('20 Joined'), findsOneWidget);
      expect(find.text('Hold'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets('non-meal challenges use unified KLIK Figma layout instead of custom card header', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const customBackendChallenge = DiscoverChallenge(
        id: 'c0a8010e-7f1b-4d32-9c44-554400000777',
        title: 'Internal Publish Test',
        description: 'Build daily consistency',
        category: 'Challenge',
        tags: ['Challenge'],
        participantCount: 1,
        points: 100,
        duration: '7 Days',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoverChallengesProvider.overrideWith(
              (ref) => _StubDiscoverNotifier(
                const DiscoverChallengesState(allChallenges: [customBackendChallenge]),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ChallengeHubPage(challenge: customBackendChallenge),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Internal Publish Test'), findsOneWidget);
      expect(find.text('Build daily consistency'), findsOneWidget);
      expect(find.text('1 Joined'), findsOneWidget);
      expect(find.text('Your Progress'), findsOneWidget);
      expect(find.text('Hold'), findsOneWidget);
      expect(find.byKey(const Key('meal_back_button')), findsOneWidget);
      expect(find.byKey(const Key('stair_back_button')), findsNothing);
      expect(find.text('+100 TP'), findsNothing);
      expect(find.text('Join'), findsNothing);
    });

    testWidgets('official challenge with SVG imageUrl renders SvgPicture instead of CachedNetworkImage', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const svgChallenge = DiscoverChallenge(
        id: 'c0a8010e-7f1b-4d32-9c44-554400000888',
        title: 'test date 25',
        description: 'tesing for the logic work',
        category: 'Challenge',
        imageUrl: 'https://api.healthtribe.com/api/v1/media/admin-uploads/challenges/c1/card/meal.svg',
        isSvg: true,
        progressPromptText: 'snap progrss',
        duration: '8 Days',
      );

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                discoverChallengesProvider.overrideWith(
                  (ref) => _StubDiscoverNotifier(
                    const DiscoverChallengesState(allChallenges: [svgChallenge]),
                  ),
                ),
              ],
              child: const MaterialApp(
                home: ChallengeHubPage(challenge: svgChallenge),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));

          expect(find.byType(CachedNetworkImage), findsNothing);
          expect(
            find.byWidgetPredicate(
              (w) => w is SvgPicture && w.bytesLoader is SvgNetworkLoader,
            ),
            findsOneWidget,
          );
        },
        createHttpClient: (_) => _MockSvgHttpClient(),
      );
    });
  });
}

class _MockSvgHttpClient implements HttpClient {
  static final List<int> _svgBytes = utf8.encode(
    '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>',
  );

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockSvgHttpClientRequest(_svgBytes);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _MockSvgHttpClientRequest(_svgBytes);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSvgHttpClientRequest implements HttpClientRequest {
  final List<int> _bytes;
  _MockSvgHttpClientRequest(this._bytes);

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  @override
  int contentLength = -1;

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async => _MockSvgHttpClientResponse(_bytes);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockSvgHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _bytes;
  _MockSvgHttpClientResponse(this._bytes);

  @override
  int get statusCode => 200;

  @override
  String get reasonPhrase => 'OK';

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  void forEach(void Function(String name, List<String> values) action) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
