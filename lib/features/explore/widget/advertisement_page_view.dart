import 'package:flutter_ad_ecommerce/shared/widgets/app_snackbar.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/constants/app_constants.dart';
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:flutter_ad_ecommerce/features/product/widgets/product_variant_picker_sheet.dart';
import 'package:flutter_ad_ecommerce/models/advertisement.dart';
import 'package:flutter_ad_ecommerce/provider/advertisement_provider.dart';
import 'package:flutter_ad_ecommerce/provider/ad_video_preloader_provider.dart';
import 'package:flutter_ad_ecommerce/service/ad_video_preloader.dart';
import 'package:flutter_ad_ecommerce/provider/cart_provider.dart';
import 'package:flutter_ad_ecommerce/provider/collection_provider.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/page_status.dart';
import 'package:flutter_ad_ecommerce/utils/events.dart';
import 'package:flutter_ad_ecommerce/utils/formatter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

class AdvertisementPageView extends ConsumerStatefulWidget {
  const AdvertisementPageView({
    super.key,
    required this.onFinishPlayingVideos,
    required this.onVideoCompleteFailed,
  });

  final void Function() onFinishPlayingVideos;
  final void Function() onVideoCompleteFailed;

  @override
  ConsumerState<AdvertisementPageView> createState() =>
      _AdvertisementPageViewState();
}

class _AdvertisementPageViewState extends ConsumerState<AdvertisementPageView>
    with WidgetsBindingObserver {
  late StreamSubscription _routeChangeSubscription;
  late final PageController _pageController;
  final List<VideoPlayerController?> _controllers = [];
  final Set<int> _initializing = {};
  int _controllerGeneration = 0;
  bool _manuallyPaused = false;

  VideoPlayerController? get _currentController =>
      _currentIndex < _controllers.length ? _controllers[_currentIndex] : null;

  bool get _canPlay =>
      mounted &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed) &&
      GoRouter.of(context).state.uri.path == Routes.explorePage;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_canPlay && !_manuallyPaused) {
      _currentController?.play();
    } else {
      _currentController?.pause();
    }
  }

  int _currentIndex = 1; // Start at 1 (first real video)
  Duration _currentVideoPosition = Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController(initialPage: 1);
    // _pageController.addListener(_onScroll);

    _routeChangeSubscription = eventBus.on<RouterChangeEvent>().listen((
      event,
    ) async {
      if (event.from == Routes.explorePage && event.to != event.from) {
        _currentController?.pause();
      } else if (event.to == Routes.explorePage &&
          _canPlay &&
          !_manuallyPaused) {
        _currentController?.play();
      }
    });

    _loadAdvertisements();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controllerGeneration++;
    super.dispose();
    for (var controller in _controllers) {
      controller?.dispose();
    }
    _pageController.dispose();
    _routeChangeSubscription.cancel();
  }

  void _loadAdvertisements() {
    if (ref.read(advertisementNotifierProvider).isDone) {
      _initializeControllers();
      return;
    }
    Future.delayed(Duration.zero, () async {
      while (mounted) {
        final ads = ref.read(advertisementNotifierProvider);
        if (ads.hasError) return;
        if (ads.isDone) {
          _initializeControllers();
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    });
  }

  void _initializeControllers() {
    _controllerGeneration++;
    _initializing.clear();
    // Clear existing controllers
    for (var controller in _controllers) {
      controller?.dispose();
    }
    _controllers.clear();

    final advertisementList =
        ref.read(advertisementNotifierProvider).data ?? [];
    if (advertisementList.isEmpty) return;

    final circularList = [
      advertisementList.last,
      ...advertisementList,
      advertisementList.first,
    ];

    // Pre-populate the controllers list with nulls.
    // Each controller will be initialized individually.
    _controllers.addAll(
      List<VideoPlayerController?>.filled(circularList.length, null),
    );

    // // Create controllers for circular list
    // for (var i = 0; i < circularList.length; i++) {
    //   // Call the new helper method to initialize each controller with a fallback
    //   _initializeControllerWithFallback(i, circularList[i]);
    // }

    // Lazily initialize only the first few controllers needed for the initial view.
    // We initialize the fake first (index 0), the real first (index 1),
    // and the upcoming second video (index 2).
    _initializeControllerWithFallback(0, circularList[0]);
    _initializeControllerWithFallback(1, circularList[1]);
    if (circularList.length > 2) {
      _initializeControllerWithFallback(2, circularList[2]);
    }
  }

  Future<void> _initializeControllerWithFallback(
    int index,
    Advertisement ad,
  ) async {
    if (_controllers[index] != null || !_initializing.add(index)) return;
    final generation = _controllerGeneration;
    final preloader = ref.read(adVideoPreloaderProvider);
    final ready = index == 1 ? preloader.takeReady(ad) : null;
    if (ready != null) {
      _controllers[index] = ready;
      _initializing.remove(index);
      // The first build can render the video immediately. Provider updates and
      // playback must wait until initState/build has finished.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            generation != _controllerGeneration ||
            !identical(_controllers[index], ready)) {
          return;
        }
        _activateController(index, ad, ready);
      });
      return;
    }
    // Only the first real slot owns the startup-prepared controller.
    final prepared = index == 1 ? preloader.take(ad) : null;
    final controller = await (prepared ?? initializeAdvertisementVideo(ad));
    if (!mounted || generation != _controllerGeneration) {
      await controller?.dispose();
      return;
    }
    _initializing.remove(index);
    if (controller == null) return;
    _controllers[index] = controller;
    _activateController(index, ad, controller);
  }

  void _activateController(
    int index,
    Advertisement ad,
    VideoPlayerController controller,
  ) {
    if (ad.isLandscape == null) {
      ref
          .read(advertisementNotifierProvider.notifier)
          .setAdvertisementIsLandscape(
            ad.id,
            controller.value.size.width > controller.value.size.height,
          );
    }
    controller.addListener(() => _onVideoPositionChange(ad.id));
    if (index == _currentIndex && _canPlay && !_manuallyPaused) {
      unawaited(controller.play());
    }
    setState(() {});
  }

  // Helper to get the circular list for display
  List<Advertisement> get circularVideoUrls {
    final advertisementList =
        ref.watch(advertisementNotifierProvider).data ?? [];
    if (advertisementList.isEmpty) return [];
    return [
      advertisementList.last,
      ...advertisementList,
      advertisementList.first,
    ];
  }

  // --- NEW METHOD ---
  void _onPageChanged(int index) {
    final circularList = circularVideoUrls;
    if (circularList.isEmpty) return;

    // --- Handle circular looping ---
    int newIndex = index;
    if (index == 0) {
      // User swiped to the fake page at the beginning
      newIndex = circularList.length - 2; // Real last page index
      _pageController.jumpToPage(newIndex);
      return; // jumpToPage will trigger onPageChanged again
    } else if (index == circularList.length - 1) {
      // User swiped to the fake page at the end
      newIndex = 1; // Real first page index
      _pageController.jumpToPage(newIndex);
      return; // jumpToPage will trigger onPageChanged again
    }

    // --- Pause old and play new video ---
    _controllers[_currentIndex]?.pause();
    if (newIndex != _currentIndex) _manuallyPaused = false;
    if (_canPlay && !_manuallyPaused) _controllers[newIndex]?.play();
    setState(() {
      _currentIndex = newIndex;
    });

    if (_controllers[newIndex] == null) {
      _initializeControllerWithFallback(newIndex, circularList[newIndex]);
    }

    // --- Manage the sliding window of controllers ---

    // Dispose of the controller that is now too far behind
    final disposeIndex = newIndex - 2;
    if (disposeIndex >= 0 && _controllers.length > disposeIndex) {
      log("Disposing controller at index $disposeIndex");
      _controllers[disposeIndex]?.dispose();
      _controllers[disposeIndex] = null;
    }

    // Initialize the controller that is coming up next
    final initializeIndex = newIndex + 1;
    if (initializeIndex < circularList.length) {
      // Only initialize if it's not already being initialized or ready
      if (_controllers[initializeIndex] == null) {
        log("Initializing controller at index $initializeIndex");
        _initializeControllerWithFallback(
          initializeIndex,
          circularList[initializeIndex],
        );
      }
    }
  }

  // void _onScroll() {
  //   final page = _pageController.page;
  //   if (page == null) return;
  //   int newIndex = page.round();

  //   // Circular scroll logic
  //   final advertisementList = ref.read(advertisementNotifierProvider).data ?? [];
  //   if (newIndex == 0) {
  //     // Swiped before first real video, jump to last real video
  //     Future.microtask(() {
  //       _pageController.jumpToPage(advertisementList.length);
  //     });
  //     newIndex = advertisementList.length;
  //   } else if (newIndex == circularVideoUrls.length - 1) {
  //     // Swiped past last real video, jump to first real video
  //     Future.microtask(() {
  //       _pageController.jumpToPage(1);
  //     });
  //     newIndex = 1;
  //   }

  //   // Check if user is trying to swipe to next video
  //   if (newIndex > _currentIndex && newIndex < circularVideoUrls.length - 1) {
  //     final currentProduct = circularVideoUrls[_currentIndex];
  //     if (!currentProduct.isCompleted) {
  //       // This logic is now redundant because of `physics`, but kept for circular scroll jumps
  //       return;
  //     }
  //   }

  //   if (newIndex != _currentIndex) {
  //     _controllers[_currentIndex]?.pause();
  //     // Reset the new video to the beginning and then play
  //     _controllers[newIndex]?.seekTo(Duration.zero);
  //     _controllers[newIndex]?.play();
  //     setState(() {
  //       _currentIndex = newIndex;
  //     });
  //   }
  // }

  Future<void> _markAdvertisementAsCompleted(
    Advertisement advertisement, {
    bool showAwardMessage = false,
  }) async {
    final onFailure = widget.onVideoCompleteFailed;
    final result = await ref
        .read(advertisementNotifierProvider.notifier)
        .markAdvertisementAsCompleted(advertisement.id);

    if (result.isFailure) {
      if (result.error == 'processing' ||
          result.error == 'target not available') {
        return;
      }
      onFailure();
      return;
    }

    if (showAwardMessage &&
        result.data == true &&
        mounted &&
        !advertisement.isCompleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        AppSnackBar(
          content: Text(
            '您已看完${AppConstants.videoCountForClaimingTreasureBox}則廣告，可獲得1個寶箱',
          ),
          kind: AppSnackBarKind.success,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _onVideoPositionChange(String advertisementId) {
    if (!_canPlay) return;
    final controller = _currentController;
    if (controller != null &&
        controller.value.isInitialized &&
        circularVideoUrls[_currentIndex].id == advertisementId) {
      final position = controller.value.position;

      setState(() {
        _currentVideoPosition = position;
      });

      final currentProduct = circularVideoUrls[_currentIndex];

      final totalWatchedMilliseconds = position.inMilliseconds;
      final requiredDuration =
          currentProduct.duration ?? controller.value.duration;
      if (currentProduct.duration == null) {
        ref
            .read(advertisementNotifierProvider.notifier)
            .setAdvertisementDuration(currentProduct.id, requiredDuration);
      }

      if (((totalWatchedMilliseconds >=
                  (requiredDuration.inMilliseconds - 100)) ||
              totalWatchedMilliseconds > 30 * 1000) &&
          (GoRouter.of(context).state.matchedLocation == Routes.explorePage)) {
        _markAdvertisementAsCompleted(currentProduct, showAwardMessage: true);
      }
    }
  }

  Widget _buildLayout({required Widget child}) {
    return Scaffold(backgroundColor: AppColors.scaffoldBgColor, body: child);
  }

  Future<void> _addAdvertisementToCart(Advertisement advertisement) async {
    final availableVariants = advertisement.variants
        .where((variant) => variant.isAvailable)
        .toList();
    if (availableVariants.isEmpty) {
      _showSnackBar('商品目前沒有可購買規格', isError: true);
      return;
    }

    final selectedVariant = availableVariants.length == 1
        ? availableVariants.first
        : await showProductVariantPickerSheet(
            context,
            productName: advertisement.productName,
            variants: availableVariants,
          );
    if (!mounted || selectedVariant == null) return;

    final result = await ref
        .read(cartProvider.notifier)
        .addCartItem(
          advertisement.productId,
          productVariantId: selectedVariant.id,
          productName: advertisement.productName,
        );
    if (!mounted) return;
    final message = result.isSuccess ? result.data : result.error;
    if (message == null) return;
    _showSnackBar(message, isError: result.isFailure);
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      AppSnackBar(
        content: Text(message),
        kind: isError ? AppSnackBarKind.error : AppSnackBarKind.success,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final adProvider = ref.watch(advertisementNotifierProvider);

    if (adProvider.hasError) {
      return _buildLayout(
        child: PageError(adProvider.error, onRetry: _loadAdvertisements),
      );
    }

    if ((adProvider.isDone && adProvider.data!.isEmpty) ||
        circularVideoUrls.isEmpty) {
      return _buildLayout(
        child: Builder(
          builder: (context) {
            Future.delayed(const Duration(milliseconds: 0), () {
              if (mounted) widget.onFinishPlayingVideos();
            });

            return const SizedBox.shrink();
          },
        ),
      );
    }

    if (adProvider.isInitial || adProvider.isLoading) {
      return _buildLayout(child: PageLoading('載入廣告中......'));
    }

    final currentProduct = circularVideoUrls[_currentIndex];

    // Use the physics property to conditionally enable/disable scrolling
    return PageView.builder(
      controller: _pageController,
      scrollDirection: Axis.vertical,
      itemCount: circularVideoUrls.length,
      // physics: currentProduct.isCompleted
      //     ? const AlwaysScrollableScrollPhysics()
      //     : const NeverScrollableScrollPhysics(),
      physics: const NeverScrollableScrollPhysics(),
      onPageChanged: _onPageChanged, // Connect our new logic
      itemBuilder: (context, index) {
        final controller = index >= _controllers.length
            ? null
            : _controllers[index];
        final product = circularVideoUrls[index];

        if (controller == null || !controller.value.isInitialized) {
          return Stack(
            fit: StackFit.expand,
            children: [
              Container(color: Colors.black),
              Align(
                alignment: Alignment.center,
                child: PageLoading('處理廣告中......'),
              ),
            ],
          );
        }

        // The original code for portrait videos
        return Stack(
          fit: StackFit.expand,
          children: [
            // A black Container to ensure the background is always black
            Container(color: Colors.black),
            FittedBox(
              fit:
                  (product.isLandscape ??
                      (controller.value.size.width >
                          controller.value.size.height))
                  ? BoxFit.contain
                  : BoxFit.cover,
              child: SizedBox(
                width: controller.value.size.width,
                height: controller.value.size.height,
                child: GestureDetector(
                  onTap: () {
                    if (controller.value.isPlaying) {
                      _manuallyPaused = true;
                      controller.pause();
                    } else {
                      _manuallyPaused = false;
                      if (_canPlay) controller.play();
                    }
                  },
                  child: VideoPlayer(controller),
                ),
              ),
            ),
            if (!controller.value.isPlaying)
              Align(
                alignment: Alignment.center,
                child: IgnorePointer(
                  child: Icon(
                    Icons.play_arrow,
                    size: 64,
                    color: AppColors.mutedTextColor,
                  ),
                ),
              ),
            if (currentProduct.isCompleted)
              Positioned(
                top: 90,
                left: MediaQuery.of(context).size.width / 2 - 90,
                child: SizedBox(
                  width: 180,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (index >= circularVideoUrls.length - 2) {
                        return widget.onFinishPlayingVideos();
                      }
                      _pageController.animateToPage(
                        index + 1,
                        duration: Durations.medium1,
                        curve: Curves.linear,
                      );
                    },
                    icon: const Icon(Icons.campaign, color: Colors.white),
                    label: Text(
                      index >= (circularVideoUrls.length - 2)
                          ? "廣告播放完畢"
                          : '觀看下則廣告',
                      style: TextStyle(color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.navbarIndicatorColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            // if (!currentProduct.isCompleted && currentProduct.duration != null)
            //   Positioned(
            //     top: 90,
            //     left: 0,
            //     right: 0,
            //     child: Align(
            //       alignment: Alignment.center,
            //       child: Builder(
            //         builder: (context) {
            //           final totalWatchedMilliSeconds =
            //               _currentVideoPosition.inMilliseconds;
            //           final requiredMilliSeconds =
            //               currentProduct.duration!.inMilliseconds;
            //           final remainingMilliSeconds =
            //               (requiredMilliSeconds - totalWatchedMilliSeconds)
            //                   .clamp(0, requiredMilliSeconds);
            //           return Text(
            //             '廣告剩餘 ${(remainingMilliSeconds / 1000).ceil()} 秒',
            //             style: const TextStyle(color: Colors.white),
            //           );
            //         },
            //       ),
            //     ),
            //   ),
            Positioned(
              bottom: 150,
              right: 18,
              child: IconButton(
                onPressed: ref.watch(collectionNotifierProvider).isProcessing
                    ? null
                    : () {
                        ref
                            .read(collectionNotifierProvider.notifier)
                            .addCollection(
                              circularVideoUrls[index].productId,
                              productName: circularVideoUrls[index].productName,
                            )
                            .then((result) {
                              if (!mounted) return;
                              final message = result.isSuccess
                                  ? result.data
                                  : result.error;
                              if (message == null) return;
                              // ignore: use_build_context_synchronously
                              ScaffoldMessenger.of(context).showSnackBar(
                                AppSnackBar(
                                  content: Text(message),
                                  kind: result.isFailure
                                      ? AppSnackBarKind.error
                                      : AppSnackBarKind.success,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            });
                      },
                icon: const Icon(Icons.bookmark_add),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.orangeAccent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 90,
              right: 18,
              child: IconButton(
                onPressed: ref.watch(cartProvider).isProcessing
                    ? null
                    : () => _addAdvertisementToCart(circularVideoUrls[index]),
                icon: const Icon(Icons.shopping_cart),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ),
            if (product.isLandscape == true)
              Positioned(
                bottom: 120,
                left: MediaQuery.of(context).size.width / 2 - 75,
                child: SizedBox(
                  width: 150,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      // 1. Pause the controller in the PageView before navigating
                      controller.pause();
                      context
                          .push(
                            Routes.advertisementVideoPlayer,
                            extra: {
                              // 2. Pass the controller instance directly
                              "controller": controller,
                              // 3. Pass the advertisement data as well
                              "advertisement": product,
                            },
                          )
                          .then((value) {
                            // Preserve a manual pause when returning to the PageView.
                            if (_canPlay && !_manuallyPaused) {
                              controller.play();
                            }
                            if (value is! Map) return;
                            // controller.seekTo(value['position'] as Duration);
                            // controller.play();
                            if (value['isCompleted'] == true) {
                              _markAdvertisementAsCompleted(currentProduct);
                            }
                          });
                    },
                    icon: const Icon(Icons.fullscreen, color: Colors.white),
                    label: const Text(
                      'Full screen',
                      style: TextStyle(color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                ),
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 12,
                    right: 12,
                    top: 12,
                    bottom: 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (circularVideoUrls[index].avatarUrl == null)
                            CircleAvatar(
                              backgroundColor: Colors.white,
                              radius: 14,
                              child: Text(
                                circularVideoUrls[index].productName[0]
                                    .toUpperCase(),
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          if (circularVideoUrls[index].avatarUrl != null)
                            CircleAvatar(
                              radius: 14,
                              backgroundImage: CachedNetworkImageProvider(
                                circularVideoUrls[index].avatarUrl!,
                              ),
                            ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              circularVideoUrls[index].title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (circularVideoUrls[index].description ??
                                      circularVideoUrls[index].productName)
                                  .replaceAll('\n', ' ')
                                  .replaceAll('\r', ' '),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          SizedBox(width: 12),
                          if (currentProduct.duration != null)
                            Builder(
                              builder: (context) {
                                final totalWatchedMilliSeconds =
                                    _currentVideoPosition.inMilliseconds;
                                final requiredMilliSeconds =
                                    currentProduct.duration!.inMilliseconds;
                                final remainingMilliSeconds =
                                    (requiredMilliSeconds -
                                            totalWatchedMilliSeconds)
                                        .clamp(0, requiredMilliSeconds);
                                return Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: Formatter.formatDuration(
                                          (remainingMilliSeconds / 1000).ceil(),
                                        ),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: Colors.red,
                  backgroundColor: Colors.grey,
                  bufferedColor: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
