import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_ad_ecommerce/models/advertisement.dart';
import 'package:flutter_ad_ecommerce/models/account_info.dart';
import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/provider/ad_video_preloader_provider.dart';
import 'package:flutter_ad_ecommerce/provider/advertisement_provider.dart';
import 'package:flutter_ad_ecommerce/provider/dio_provider.dart';
import 'package:flutter_ad_ecommerce/service/ad_video_preloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

Advertisement ad(String id, {String? url}) => Advertisement(
  id: id,
  title: id,
  videoUrl: url ?? 'https://example.test/$id.mp4',
  productId: 'product',
  productName: 'Product',
  price: 1,
);

class FakeVideo extends VideoPlayerController {
  FakeVideo({this.fail = false}) : super.asset('test');
  final bool fail;
  int initializations = 0, disposals = 0, plays = 0;
  bool looping = false;
  @override
  Future<void> initialize() async {
    initializations++;
    if (fail) throw StateError('video unavailable');
    value = VideoPlayerValue(
      duration: const Duration(seconds: 30),
      isInitialized: true,
    );
  }

  @override
  Future<void> setLooping(bool value) async {
    looping = value;
  }

  @override
  Future<void> play() async {
    plays++;
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await super.dispose();
  }
}

class Account extends AccountNotifier {
  @override
  AccountInfo build() => AccountInfo.zero().copyWith(id: 'a');
  void switchUser() => state = AccountInfo.zero().copyWith(id: 'b');
}

void main() {
  test(
    'ready video transfers synchronously and is owned only by the page',
    () async {
      final video = FakeVideo();
      final preloader = AdVideoPreloader(initialize: (_) async => video);
      preloader.prepare(ad('a'));
      await Future<void>.delayed(Duration.zero);
      expect(preloader.takeReady(ad('other')), isNull);
      expect(preloader.takeReady(ad('a')), same(video));
      expect(preloader.takeReady(ad('a')), isNull);
      expect(preloader.take(ad('a')), isNull);
      preloader.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(video.disposals, 0);
      await video.dispose();
    },
  );

  test(
    'preparation initializes and loops but never plays; player takes the same controller once',
    () async {
      final video = FakeVideo();
      var calls = 0;
      final preloader = AdVideoPreloader(
        initialize: (item) {
          calls++;
          return initializeAdvertisementVideo(
            item,
            networkController: (_) => video,
          );
        },
      );
      preloader.prepare(ad('a'));
      preloader.prepare(ad('a'));
      final prepared = await preloader.take(ad('a'));
      expect(prepared, same(video));
      expect(calls, 1);
      expect(video.initializations, 1);
      expect(video.looping, isTrue);
      expect(video.plays, 0);
      expect(preloader.take(ad('a')), isNull);
      preloader.dispose();
      expect(video.disposals, 0); // Ownership transferred to the page.
      await video.dispose();
    },
  );

  test(
    'entering during preparation joins the existing initialization',
    () async {
      final pending = Completer<VideoPlayerController?>();
      final video = FakeVideo();
      var calls = 0;
      final preloader = AdVideoPreloader(
        initialize: (_) {
          calls++;
          return pending.future;
        },
      );
      preloader.prepare(ad('a'));
      expect(preloader.takeReady(ad('a')), isNull);
      final taken = preloader.take(ad('a'))!;
      preloader.clear();
      pending.complete(video);
      expect(await taken, same(video));
      expect(calls, 1);
      expect(video.disposals, 0);
      await video.dispose();
      preloader.dispose();
    },
  );

  test(
    'replacement and disposal clean up both pending and ready videos',
    () async {
      final pending = Completer<VideoPlayerController?>();
      final first = FakeVideo(), second = FakeVideo();
      final preloader = AdVideoPreloader(
        initialize: (item) async => item.id == 'a' ? pending.future : second,
      );
      preloader.prepare(ad('a'));
      preloader.prepare(ad('b'));
      expect(preloader.take(ad('a')), isNull);
      pending.complete(first);
      await Future<void>.delayed(Duration.zero);
      expect(first.disposals, 1);
      preloader.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(second.disposals, 1);
      preloader.prepare(ad('c'));
      expect(preloader.take(ad('c')), isNull);
    },
  );

  test('same ID with a different media URL cannot reuse stale video', () async {
    final old = FakeVideo();
    final preloader = AdVideoPreloader(initialize: (_) async => old);
    preloader.prepare(ad('a'));
    expect(
      preloader.take(ad('a', url: 'https://example.test/new.mp4')),
      isNull,
    );
    preloader.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(old.disposals, 1);
  });

  test(
    'failed network controller is disposed before preparing paused fallback',
    () async {
      final network = FakeVideo(fail: true), fallback = FakeVideo();
      final result = await initializeAdvertisementVideo(
        ad('a'),
        networkController: (_) => network,
        assetController: (_) => fallback,
      );
      expect(result, same(fallback));
      expect(network.disposals, 1);
      expect(fallback.initializations, 1);
      expect(fallback.plays, 0);
      await fallback.dispose();
    },
  );

  test('failed fallback is also disposed and returns a cache miss', () async {
    final fallback = FakeVideo(fail: true);
    expect(
      await initializeAdvertisementVideo(
        ad('a', url: ''),
        assetController: (_) => fallback,
      ),
      isNull,
    );
    expect(fallback.disposals, 1);
  });

  test(
    'list preload prepares only the first ad and rejects a response from an old account',
    () async {
      final videos = <FakeVideo>[];
      final preparedIds = <String>[];
      final preloader = AdVideoPreloader(
        initialize: (item) async {
          preparedIds.add(item.id);
          final video = FakeVideo();
          videos.add(video);
          return video;
        },
      );
      final dio = Dio();
      RequestInterceptorHandler? held;
      var hold = false;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (hold) {
              held = handler;
              return;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'success': true,
                  'data': {
                    'advertisements': [
                      {'id': 'a', 'video_url': 'https://example.test/a.mp4'},
                      {'id': 'b', 'video_url': 'https://example.test/b.mp4'},
                    ],
                  },
                },
              ),
            );
          },
        ),
      );
      final container = ProviderContainer(
        overrides: [
          dioProvider.overrideWithValue(dio),
          accountNotifierProvider.overrideWith(Account.new),
          adVideoPreloaderProvider.overrideWithValue(preloader),
        ],
      );
      final subscription = container.listen(
        advertisementNotifierProvider,
        (_, _) {},
      );
      final notifier = container.read(advertisementNotifierProvider.notifier);
      await notifier.loadAdvertisements(limit: 2);
      expect(preparedIds, ['a']);
      expect(videos.single.plays, 0);
      expect(container.read(advertisementNotifierProvider).data, hasLength(2));
      hold = true;
      final request = notifier.loadAdvertisements(limit: 2);
      while (held == null) {
        await Future<void>.delayed(Duration.zero);
      }
      (container.read(accountNotifierProvider.notifier) as Account)
          .switchUser();
      held!.resolve(
        Response(
          requestOptions: RequestOptions(),
          data: {
            'success': true,
            'data': {
              'advertisements': [
                {'id': 'old-account'},
              ],
            },
          },
        ),
      );
      await request;
      expect(preparedIds, ['a']);
      expect(videos.single.disposals, 1);
      subscription.close();
      container.dispose();
      preloader.dispose();
      dio.close(force: true);
    },
  );
}
