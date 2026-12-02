import 'dart:async';
import 'dart:developer';

import 'package:flutter_ad_ecommerce/models/advertisement.dart';
import 'package:video_player/video_player.dart';

/// Initializes media without playing it or attaching watch/reward listeners.
Future<VideoPlayerController?> initializeAdvertisementVideo(
  Advertisement ad, {
  VideoPlayerController Function(String)? networkController,
  VideoPlayerController Function(String)? assetController,
}) async {
  VideoPlayerController? controller;
  try {
    if (ad.videoUrl.trim().isEmpty) throw const FormatException('Empty ad URL');
    controller =
        (networkController ??
        (url) => VideoPlayerController.networkUrl(Uri.parse(url)))(ad.videoUrl);
    await controller.initialize();
    await controller.setLooping(true);
    return controller;
  } catch (error) {
    await controller?.dispose();
    log('Could not prepare ad ${ad.id}; trying fallback: $error');
  }
  controller = null;
  try {
    controller = (assetController ?? VideoPlayerController.asset)(
      ad.fallbackVideoUrl ?? Advertisement.defaultFallbackVideoUrl,
    );
    await controller.initialize();
    await controller.setLooping(true);
    return controller;
  } catch (error) {
    await controller?.dispose();
    log('Could not prepare fallback for ad ${ad.id}: $error');
    return null;
  }
}

class _PreparedAd {
  _PreparedAd(this.key, this.future);
  final (String, String, String?) key;
  final Future<VideoPlayerController?> future;
  VideoPlayerController? ready;
}

/// Holds at most one paused video; taking it transfers disposal to the player.
class AdVideoPreloader {
  AdVideoPreloader({this.initialize = initializeAdvertisementVideo});
  final Future<VideoPlayerController?> Function(Advertisement) initialize;
  _PreparedAd? _prepared;
  bool _disposed = false;

  (String, String, String?) _key(Advertisement ad) =>
      (ad.id, ad.videoUrl, ad.fallbackVideoUrl);

  void prepare(Advertisement ad) {
    if (_disposed || _prepared?.key == _key(ad)) return;
    clear();
    // Convert failures to a cache miss; the list itself remains usable.
    final future = Future<VideoPlayerController?>.sync(() => initialize(ad))
        .catchError((Object error, StackTrace stack) {
          log('Ad preparation failed', error: error, stackTrace: stack);
          return null;
        });
    final prepared = _PreparedAd(_key(ad), future);
    _prepared = prepared;
    unawaited(
      future.then((controller) {
        if (identical(_prepared, prepared)) prepared.ready = controller;
      }),
    );
  }

  /// Transfers a completed video immediately, without a loading frame.
  /// A pending preparation remains available through [take].
  VideoPlayerController? takeReady(Advertisement ad) {
    if (_disposed || _prepared?.key != _key(ad)) return null;
    final controller = _prepared!.ready;
    if (controller == null) return null;
    _prepared = null;
    return controller;
  }

  Future<VideoPlayerController?>? take(Advertisement ad) {
    if (_disposed || _prepared?.key != _key(ad)) return null;
    final prepared = _prepared!;
    _prepared = null;
    return prepared.future;
  }

  void clear() {
    final old = _prepared;
    _prepared = null;
    if (old != null) {
      unawaited(old.future.then((controller) => controller?.dispose()));
    }
  }

  void dispose() {
    _disposed = true;
    clear();
  }
}
