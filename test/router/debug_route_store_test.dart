import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_ad_ecommerce/models/product.dart';
import 'package:flutter_ad_ecommerce/router/debug_route_store.dart';
import 'package:flutter_ad_ecommerce/router/router.dart';
import 'package:flutter_ad_ecommerce/router/routes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences preferences;
  late DebugRouteStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    store = DebugRouteStore(preferences, flavor: 'dev');
  });

  test(
    'a new store restores the last tab only for its account and flavor',
    () async {
      await store.save('user-a', Uri.parse(Routes.cartPage), null);
      final restarted = DebugRouteStore(preferences, flavor: 'dev');
      expect(restarted.read('user-a')?.location, Routes.cartPage);
      expect(restarted.read('user-b'), isNull);
      expect(restarted.read(null), isNull);
      expect(
        DebugRouteStore(preferences, flavor: 'stg').read('user-a'),
        isNull,
      );
      await store.clear();
      expect(restarted.read('user-a'), isNull);
    },
  );

  test(
    'product restoration saves identifiers and read-only variant flags only',
    () async {
      await store.save('user', Uri.parse(Routes.singleProductDetails), {
        'product': Product.fromApiResponseMap({
          'id': 'product-a',
          'name': 'Old name',
        }),
        'productVariantId': 'variant-b',
        'hideAddCartItemButton': true,
        'onComplete': () {},
      });
      final snapshot = store.read('user')!;
      expect(snapshot.location, Routes.singleProductDetails);
      expect(snapshot.parent, Routes.productPage);
      expect(snapshot.extra, {
        'productId': 'product-a',
        'productVariantId': 'variant-b',
        'hideAddCartItemButton': true,
      });
      expect(preferences.getString(store.key), isNot(contains('Old name')));
    },
  );

  test('detail IDs survive and missing IDs fall back to their list', () async {
    for (final entry in [
      (Routes.singleOrderDetails, 'orderId', Routes.orderPage),
      (Routes.chatroomPage, 'chatRoomId', Routes.chatroomListPage),
      (Routes.singleMessageDetails, 'messageId', Routes.messagePage),
    ]) {
      await store.save('user', Uri.parse(entry.$1), {entry.$2: 'id-1'});
      expect(store.read('user')?.extra, {entry.$2: 'id-1'});
      expect(store.read('user')?.parent, entry.$3);
      await store.save('user', Uri.parse(entry.$1), null);
      expect(store.read('user')?.location, entry.$3);
    }
    await store.save('user', Uri.parse('/order/order-2'), null);
    expect(store.read('user')?.extra, {'orderId': 'order-2'});
  });

  test(
    'checkout falls back to cart and transient previews keep the previous page',
    () async {
      for (final path in [Routes.paymentSettingsPage, Routes.ecPayPage]) {
        await store.save('user', Uri.parse(path), {
          'paymentToken': 'do-not-save',
        });
        expect(store.read('user')?.location, Routes.cartPage);
        expect(
          preferences.getString(store.key),
          isNot(contains('do-not-save')),
        );
      }
      await store.save('user', Uri.parse(Routes.photoView), {
        'urlImages': ['private'],
      });
      expect(store.read('user')?.location, Routes.cartPage);
    },
  );

  test('invalid and obsolete stored routes are ignored', () async {
    await preferences.setString(store.key, '{invalid');
    expect(store.read('user'), isNull);
    await preferences.setString(
      store.key,
      jsonEncode({'owner': 'user', 'location': '/removed-route'}),
    );
    expect(store.read('user'), isNull);
  });

  testWidgets(
    'pushed detail and pop record the visible page, not the base URI',
    (tester) async {
      final router = GoRouter(
        initialLocation: Routes.orderPage,
        routes: [
          for (final path in [Routes.orderPage, Routes.singleOrderDetails])
            GoRoute(path: path, builder: (_, _) => const SizedBox()),
        ],
      );
      router.routerDelegate.addListener(() {
        store.save('user', router.state.uri, router.state.extra);
      });
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      router.push(Routes.singleOrderDetails, extra: {'orderId': 'order-a'});
      await tester.pumpAndSettle();
      expect(store.read('user')?.location, Routes.singleOrderDetails);
      expect(store.read('user')?.extra, {'orderId': 'order-a'});
      router.pop();
      await tester.pumpAndSettle();
      expect(store.read('user')?.location, Routes.orderPage);
      await tester.pumpWidget(const SizedBox());
      router.dispose();
    },
  );

  testWidgets(
    'restored details reload by ID and have a working back destination',
    (tester) async {
      await store.save('user', Uri.parse(Routes.singleOrderDetails), {
        'orderId': 'order-a',
      });
      final snapshot = store.read('user')!;
      final router = GoRouter(
        initialLocation: Routes.homePage,
        routes: [
          for (final path in [
            Routes.homePage,
            Routes.minePage,
            Routes.orderPage,
            Routes.singleOrderDetails,
          ])
            GoRoute(path: path, builder: (_, state) => Text(state.uri.path)),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      final restoration = snapshot.reopen(router, canContinue: () => true);
      await tester.pumpAndSettle();
      await restoration;
      expect(router.state.uri.path, Routes.singleOrderDetails);
      expect(router.state.extra, {'orderId': 'order-a'});
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, Routes.orderPage);
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, Routes.minePage);
      await tester.pumpWidget(const SizedBox());
      router.dispose();
    },
  );

  testWidgets('restored order history can go back to Mine', (tester) async {
    await store.save('user', Uri.parse(Routes.orderPage), null);
    final restarted = DebugRouteStore(preferences, flavor: 'dev');
    final router = GoRouter(
      initialLocation: Routes.homePage,
      routes: [
        for (final path in [Routes.homePage, Routes.minePage, Routes.orderPage])
          GoRoute(
            path: path,
            builder: (_, state) =>
                Scaffold(appBar: AppBar(title: Text(state.uri.path))),
          ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    final restoration = restarted
        .read('user')!
        .reopen(router, canContinue: () => true);
    await tester.pumpAndSettle();
    await restoration;
    expect(router.state.uri.path, Routes.orderPage);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, Routes.minePage);
    await tester.pumpWidget(const SizedBox());
    router.dispose();
  });

  final restorationCases = <(String, Map<String, dynamic>?, List<String>)>[
    (Routes.collectionPage, null, [Routes.collectionPage, Routes.minePage]),
    (Routes.orderPage, null, [Routes.orderPage, Routes.minePage]),
    (Routes.chatroomListPage, null, [Routes.chatroomListPage, Routes.minePage]),
    (Routes.accountDelivery, null, [Routes.accountDelivery, Routes.minePage]),
    (Routes.help, null, [Routes.help, Routes.minePage]),
    (Routes.messagePage, null, [Routes.messagePage, Routes.homePage]),
    (Routes.mineProfilePage, null, [Routes.mineProfilePage, Routes.minePage]),
    (
      Routes.singleOrderDetails,
      {'orderId': 'order'},
      [Routes.singleOrderDetails, Routes.orderPage, Routes.minePage],
    ),
    (
      Routes.chatroomPage,
      {'chatRoomId': 'room'},
      [Routes.chatroomPage, Routes.chatroomListPage, Routes.minePage],
    ),
    (
      Routes.singleMessageDetails,
      {'messageId': 'message'},
      [Routes.singleMessageDetails, Routes.messagePage, Routes.homePage],
    ),
    (
      Routes.singleProductDetails,
      {'productId': 'product'},
      [Routes.singleProductDetails, Routes.productPage],
    ),
    (
      Routes.singleProductDetails,
      {'productId': 'product', 'removeFromCollection': true},
      [Routes.singleProductDetails, Routes.collectionPage, Routes.minePage],
    ),
    (Routes.singleOrderDetails, null, [Routes.orderPage, Routes.minePage]),
    (Routes.chatroomPage, null, [Routes.chatroomListPage, Routes.minePage]),
    (Routes.singleMessageDetails, null, [Routes.messagePage, Routes.homePage]),
    (Routes.tradeDocumentPage, null, [Routes.orderPage, Routes.minePage]),
  ];
  for (var index = 0; index < restorationCases.length; index++) {
    final (location, extra, backPath) = restorationCases[index];
    testWidgets('restart back navigation $index: ${backPath.join(" → ")}', (
      tester,
    ) async {
      await store.save('user', Uri.parse(location), extra);
      final restarted = DebugRouteStore(preferences, flavor: 'dev');
      Widget page(BuildContext context, GoRouterState state) =>
          Scaffold(appBar: AppBar(title: Text(state.uri.path)));
      final router = GoRouter(
        initialLocation: Routes.homePage,
        routes: [
          ShellRoute(
            builder: (_, _, child) => Scaffold(
              body: child,
              bottomNavigationBar: const Text('Bottom navigation'),
            ),
            routes: [
              for (final tab in [
                Routes.homePage,
                Routes.explorePage,
                Routes.productPage,
                Routes.cartPage,
              ])
                GoRoute(path: tab, builder: page),
              GoRoute(
                path: Routes.minePage,
                builder: page,
                routes: [GoRoute(path: 'profile', builder: page)],
              ),
            ],
          ),
          for (final path in [
            Routes.collectionPage,
            Routes.orderPage,
            Routes.chatroomListPage,
            Routes.accountDelivery,
            Routes.help,
            Routes.messagePage,
            Routes.singleOrderDetails,
            Routes.chatroomPage,
            Routes.singleMessageDetails,
            Routes.singleProductDetails,
          ])
            GoRoute(path: path, builder: page),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      final restoration = restarted
          .read('user')!
          .reopen(router, canContinue: () => true);
      await tester.pumpAndSettle();
      await restoration;
      for (var step = 0; step < backPath.length; step++) {
        expect(router.state.uri.path, backPath[step]);
        if (step < backPath.length - 1) {
          expect(router.canPop(), isTrue);
          await tester.tap(find.byType(BackButton).hitTestable());
          await tester.pumpAndSettle();
        }
      }
      expect(find.text('Bottom navigation'), findsOneWidget);
      expect(router.canPop(), isFalse);
      await tester.pumpWidget(const SizedBox());
      router.dispose();
    });
  }

  test(
    'consent has a return destination for completion without changing its back restriction',
    () {
      final snapshot = DebugRouteSnapshot.fromRoute(
        Uri.parse(Routes.userConsentPage),
        null,
      )!;
      expect(snapshot.parent, Routes.homePage);
    },
  );

  testWidgets('a retained debug router reflects startup session changes', (
    tester,
  ) async {
    final session = ValueNotifier<RouterSession>((
      isLoggedIn: false,
      isLoading: true,
      error: null,
    ));
    addTearDown(session.dispose);
    final router = getRouter(
      initialLocation: Routes.cartPage,
      isLoggedIn: false,
      isLoading: true,
      session: session,
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    session.value = (
      isLoggedIn: false,
      isLoading: false,
      error: 'test startup error',
    );
    router.refresh();
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    expect(find.text('Failed to login test startup error'), findsOneWidget);
    expect(router.state.uri.path, Routes.cartPage);
    await tester.pumpWidget(const SizedBox());
    router.dispose();
  });
}
