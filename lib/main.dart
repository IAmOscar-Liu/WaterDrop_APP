import 'package:flutter_ad_ecommerce/provider/user_consent_provider.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/consent_session_host.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_ad_ecommerce/router/debug_route_store.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:flutter_ad_ecommerce/service/notification_tap_service.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/app_snackbar.dart';
import 'package:flutter_ad_ecommerce/shared/widgets/app_dialog.dart';
import 'package:flutter_ad_ecommerce/features/message/widgets/notification_sync_host.dart';
import 'dart:async';
import 'package:flutter_ad_ecommerce/features/app_badge/app_badge_host.dart';
import 'package:flutter_ad_ecommerce/provider/app_badge_provider.dart';
import 'package:flutter_ad_ecommerce/provider/session_logout_provider.dart';
import 'dart:convert';
import 'dart:developer';
import 'dart:math' show min;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ad_ecommerce/app_flavor.dart';
import 'package:flutter_ad_ecommerce/constants/app_constants.dart';
import 'package:flutter_ad_ecommerce/features/chatroom/widget/chat_sync_host.dart';
import 'package:flutter_ad_ecommerce/constants/colors.dart';
import 'package:flutter_ad_ecommerce/provider/account_provider.dart';
import 'package:flutter_ad_ecommerce/provider/advertisement_provider.dart';
import 'package:flutter_ad_ecommerce/provider/cart_provider.dart';
import 'package:flutter_ad_ecommerce/provider/message_stats_provider.dart';
import 'package:flutter_ad_ecommerce/provider/product_category_provider.dart';
import 'package:flutter_ad_ecommerce/provider/product_provider.dart';
import 'package:flutter_ad_ecommerce/provider/system_provider.dart';
import 'package:flutter_ad_ecommerce/router/router.dart';
import 'package:flutter_ad_ecommerce/service/firebase_messaging_service.dart';
import 'package:flutter_ad_ecommerce/service/local_notification_service.dart';
import 'package:flutter_ad_ecommerce/utils/api_call_manager.dart';
import 'package:flutter_ad_ecommerce/utils/events.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

Future<void> main() => bootstrap(AppFlavor.current);

Future<void> bootstrap(AppFlavor flavor) async {
  AppFlavor.configure(flavor);

  // WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  // Set preferred orientations to portrait only and initialize Firebase concurrently
  await Future.wait([
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]),
    Firebase.initializeApp(options: flavor.firebaseOptions),
  ]);

  final localNotificationService = LocalNotificationService.instance();
  await localNotificationService.init();

  final firebaseMessagingService = FirebaseMessagingService.instance();
  await firebaseMessagingService.init(
    localNotificationService: localNotificationService,
  );

  DebugRouteStore? debugRouteStore;
  if (kDebugMode) {
    try {
      debugRouteStore = DebugRouteStore(
        await SharedPreferences.getInstance(),
        flavor: flavor.name,
      );
    } catch (error) {
      debugPrint('Could not load debug page storage: $error');
    }
  }
  runApp(ProviderScope(child: MyApp(debugRouteStore: debugRouteStore)));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key, this.debugRouteStore});

  final DebugRouteStore? debugRouteStore;

  static void loadAdDailyStats(BuildContext context) {
    _MyAppState? state = context.findAncestorStateOfType<_MyAppState>();
    state?._loadAdDailyStats();
  }

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  bool isLoggedIn = false;
  bool isLoading = true;
  dynamic error;
  late final Stream<User?> _authStateChanges;
  late StreamSubscription _tokenChangeSubscription;
  StreamSubscription<RemoteMessage>? _foregroundMessages;
  StreamSubscription<User?>? _authSubscription;
  int _authGeneration = 0;
  bool _loginTransition = false;
  ProviderSubscription<bool>? _consentSubscription;
  GoRouter? _debugRouter;
  ValueNotifier<RouterSession>? _debugSession;
  bool _debugStartupPending = true;

  void _saveDebugRoute() {
    final router = _debugRouter;
    final owner = FirebaseAuth.instance.currentUser?.uid;
    if (!kDebugMode ||
        _debugStartupPending ||
        isLoading ||
        !isLoggedIn ||
        error != null ||
        owner == null ||
        router == null ||
        router.routerDelegate.currentConfiguration.isEmpty) {
      return;
    }
    unawaited(
      widget.debugRouteStore?.save(owner, router.state.uri, router.state.extra),
    );
  }

  void _refreshDebugRouting() {
    if (!kDebugMode) return;
    final router = _debugRouter;
    if (router == null) return;
    _debugSession!.value = (
      isLoggedIn: isLoggedIn,
      isLoading: isLoading,
      error: error,
    );
    if (!_debugStartupPending || isLoading || error != null) return;
    final generation = _authGeneration;
    final owner = FirebaseAuth.instance.currentUser?.uid;
    final snapshot = isLoggedIn ? widget.debugRouteStore?.read(owner) : null;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || generation != _authGeneration) return;
      // Explicit launch links and notification navigation take precedence.
      final platformRoute =
          WidgetsBinding.instance.platformDispatcher.defaultRouteName;
      final location = router.state.uri.path;
      final canRestore =
          snapshot != null &&
          (platformRoute == '/' || platformRoute == Routes.homePage) &&
          (location == Routes.homePage || location == Routes.signIn) &&
          pendingNotificationTap.value == null;
      if (canRestore) {
        await snapshot.reopen(
          router,
          canContinue: () =>
              mounted &&
              generation == _authGeneration &&
              pendingNotificationTap.value == null,
        );
      }
      WidgetsBinding.instance.ensureVisualUpdate();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _authGeneration) return;
      _debugStartupPending = false;
      _saveDebugRoute();
    });
  }

  @override
  void initState() {
    super.initState();
    _consentSubscription = ref.listenManual(
      userConsentProvider.select((c) => c.blocksAccess),
      (previous, blocked) {
        if (previous == true &&
            !blocked &&
            isLoggedIn &&
            !_loginTransition &&
            ref.read(userConsentProvider).owner != null) {
          unawaited(_handleLoginAftermath());
        }
      },
    );
    if (kDebugMode) {
      _debugSession = ValueNotifier((
        isLoggedIn: isLoggedIn,
        isLoading: isLoading,
        error: error,
      ));
      _debugRouter = getRouter(
        isLoggedIn: isLoggedIn,
        isLoading: isLoading,
        session: _debugSession,
      );
      _debugRouter!.routerDelegate.addListener(_saveDebugRoute);
    }

    Future.delayed(const Duration(milliseconds: 1500), () {
      FlutterNativeSplash.remove();
    });

    _authStateChanges = FirebaseAuth.instance.authStateChanges();
    _authSubscription = _authStateChanges.listen((user) async {
      final generation = ++_authGeneration;
      log("authStateChanges");
      final accountNotifier = ref.read(accountNotifierProvider.notifier);
      if (user != null) {
        if (ref.read(accountNotifierProvider).oauthId.isNotEmpty &&
            ref.read(accountNotifierProvider).oauthId != user.uid) {
          ref.read(appBadgeProvider).configureSession(null, foreground: false);
        }
        // use user.uid
        final String currentTimeZone = await FlutterTimezone.getLocalTimezone();
        log("current timezone: $currentTimeZone");
        if (!mounted || generation != _authGeneration) return;
        _loginTransition = true;
        final result = await accountNotifier.loadAccountInfo(
          user,
          timezone: currentTimeZone,
        );
        if (!mounted || generation != _authGeneration) return;
        _loginTransition = false;
        if (result.isSuccess) {
          setState(() {
            isLoggedIn = true;
            isLoading = false;
          });
          _refreshDebugRouting();
          if (!ref.read(userConsentProvider).blocksAccess) {
            unawaited(_handleLoginAftermath());
          }
        } else {
          setState(() {
            isLoggedIn = false;
            isLoading = false;
            error = result.error;
          });
          _refreshDebugRouting();
        }
      } else {
        _loginTransition = false;
        ref.read(systemNotifierProvider.notifier).clearSessionCredentials();
        ref.read(appBadgeProvider).configureSession(null, foreground: false);
        await _foregroundMessages?.cancel();
        if (!mounted || generation != _authGeneration) return;
        _foregroundMessages = null;
        accountNotifier.reset();
        ref.invalidate(productNotifierProvider);
        // Explicit logout removes registration before Firebase credentials end.
        setState(() {
          isLoggedIn = false;
          isLoading = false;
        });
        if (kDebugMode) unawaited(widget.debugRouteStore?.clear());
        _refreshDebugRouting();
      }
    });

    _tokenChangeSubscription = eventBus.on<TokenChangeEvent>().listen((
      event,
    ) async {
      if (event.token != null &&
          isLoggedIn &&
          FirebaseAuth.instance.currentUser != null &&
          !ref.read(userConsentProvider).blocksAccess) {
        await ref.read(deviceRegistrationProvider).register(event.token!);
      }
    });
  }

  @override
  void dispose() {
    _authGeneration++;
    _consentSubscription?.close();
    _debugRouter?.routerDelegate.removeListener(_saveDebugRoute);
    _debugRouter?.dispose();
    _debugSession?.dispose();
    _authSubscription?.cancel();
    super.dispose();
    _tokenChangeSubscription.cancel();
    _foregroundMessages?.cancel();
  }

  Future<void> _handleLoginAftermath() async {
    if (ref.read(userConsentProvider).blocksAccess) return;
    final loginAccount = ref.read(accountNotifierProvider).id;
    final String? fcmToken = await FirebaseMessaging.instance.getToken();
    if (!mounted ||
        !isLoggedIn ||
        ref.read(accountNotifierProvider).id != loginAccount ||
        ref.read(userConsentProvider).blocksAccess) {
      return;
    }
    if (fcmToken != null) {
      await ref.read(deviceRegistrationProvider).register(fcmToken);
    }

    await _foregroundMessages?.cancel();
    if (!mounted ||
        !isLoggedIn ||
        ref.read(accountNotifierProvider).id != loginAccount ||
        ref.read(userConsentProvider).blocksAccess) {
      return;
    }
    _foregroundMessages = FirebaseMessaging.onMessage.listen((message) {
      final badge = ref.read(appBadgeProvider);
      badge.handlePush(message.data);
      final recipient = message.data['badgeUserId'];
      if (message.data['command'] == 'badge_sync' ||
          (recipient != null &&
              recipient != ref.read(accountNotifierProvider).id)) {
        return;
      }
      final notificationData = message.notification;
      if (notificationData != null) {
        final system = ref.read(systemNotifierProvider);
        if ((message.data['command'] == "explore" && system.isInExplorePage) ||
            (message.data['command'] == "chat_message" &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed &&
                system.currentChatRoomId == message.data['chatRoomId'])) {
          return;
        }
        LocalNotificationService.instance().showNotification(
          notificationData.title,
          notificationData.body,
          jsonEncode(message.data),
        );
      }
    });

    ref.read(productCategoryProvider.notifier).loadProductCategory();
    ApiCallManager.updateApiCallTimestamp(productListApiCacheKey);
    unawaited(
      ref
          .read(productNotifierProvider.notifier)
          .loadProducts(reuseExisting: true),
    );
    ref.read(cartProvider.notifier).loadCartItems();
    ref.read(messageStatsNotifierProvider.notifier).loadMessageStats();
    ref.read(systemNotifierProvider.notifier).loadSystemInfo();
    ref.read(systemNotifierProvider.notifier).loadProductRecommendation();
    ref.read(systemNotifierProvider.notifier).loadCustomerSupportContent();
    ref.read(systemNotifierProvider.notifier).loadBankList();

    _loadAdDailyStats();
  }

  Future<void> _loadAdDailyStats() async {
    if (ref.read(userConsentProvider).blocksAccess) return;
    ApiCallManager.updateApiCallTimestamp("advertisements");
    final result = await ref
        .read(systemNotifierProvider.notifier)
        .getAdDailyStats();
    log("remaining videos: ${result.data?.remainingVideoCount ?? 0}");
    if (result.isSuccess && result.data!.canWatchMoreVideo) {
      ref
          .read(advertisementNotifierProvider.notifier)
          .loadAdvertisements(limit: min(20, result.data!.remainingVideoCount));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      builder: (context, child) {
        Widget content = child ?? const SizedBox.shrink();
        if (AppConstants.chatSseEnabled) {
          content = ChatSyncHost(loggedIn: isLoggedIn, child: content);
        }
        if (AppConstants.notificationSseEnabled) {
          content = NotificationSyncHost(loggedIn: isLoggedIn, child: content);
        }
        return ConsentSessionHost(
          child: AppBadgeHost(
            loggedIn: isLoggedIn,
            sessionReady: !isLoading,
            child: content,
          ),
        );
      },
      routerConfig:
          _debugRouter ??
          getRouter(isLoading: isLoading, isLoggedIn: isLoggedIn, error: error),
      debugShowCheckedModeBanner: false,
      theme:
          ThemeData.from(
            colorScheme: ColorScheme.fromSeed(
              seedColor: AppColors.navbarIndicatorColor,
            ),
          ).copyWith(
            dialogTheme: AppDialogs.theme,
            snackBarTheme: AppSnackBar.theme,
          ),
    );
  }
}
